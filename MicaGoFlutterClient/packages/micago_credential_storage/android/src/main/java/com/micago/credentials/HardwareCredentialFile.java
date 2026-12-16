package com.micago.credentials;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.InvalidKeyException;
import java.security.Key;
import java.security.KeyStore;
import java.security.UnrecoverableKeyException;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Hardware-backed AndroidKeyStore AES-256-GCM credential file.
 *
 * Uses a dedicated non-biometric KeyStore key (no setUserAuthenticationRequired,
 * no BiometricPrompt, no SharedPreferences migration state machine) paired with
 * AtomicFile in noBackupFilesDir so credentials survive restarts, lock-screen
 * background wakes, and concurrent FlutterEngine launches cleanly.
 */
final class HardwareCredentialFile {
    private static final String KEYSTORE_PROVIDER = "AndroidKeyStore";
    private static final String TRANSFORMATION = "AES/GCM/NoPadding";
    private static final String DEFAULT_KEY_ALIAS = "com.micago.message.credentials.aes256gcm.v1";
    private static final int FORMAT = 1;
    private static final int GCM_TAG_BITS = 128;
    private static final int MAX_BYTES = 1024 * 1024;
    private static final int MAX_IV_BYTES = 64;
    private static final byte[] AAD =
        "micago.connection_profile.keystore.v1".getBytes(StandardCharsets.UTF_8);

    private HardwareCredentialFile() {}

    static void write(AtomicFile file, String value) throws Exception {
        write(file, value, DEFAULT_KEY_ALIAS);
    }

    static void write(AtomicFile file, String value, String alias) throws Exception {
        byte[] plaintext = value.getBytes(StandardCharsets.UTF_8);
        if (plaintext.length > MAX_BYTES) {
            throw new IllegalArgumentException("Credential payload exceeds maximum size");
        }
        try {
            byte[] encoded;
            try {
                encoded = encryptPayload(plaintext, getOrCreateKey(alias, false));
            } catch (UnrecoverableKeyException | InvalidKeyException stale) {
                // KeyStore alias was invalidated (e.g. OS update or key corruption);
                // regenerate cleanly for this new write.
                encoded = encryptPayload(plaintext, getOrCreateKey(alias, true));
            }
            FileOutputStream stream = file.startWrite();
            try {
                stream.write(encoded);
                file.finishWrite(stream);
            } catch (Exception failure) {
                file.failWrite(stream);
                throw failure;
            }
        } finally {
            Arrays.fill(plaintext, (byte) 0);
        }
    }

    static String read(AtomicFile file) throws Exception {
        return read(file, DEFAULT_KEY_ALIAS);
    }

    static String read(AtomicFile file, String alias) throws Exception {
        if (!exists(file)) return null;
        SecretKey key = getExistingKey(alias);
        if (key == null) {
            throw new IllegalStateException("AndroidKeyStore key is missing");
        }
        try (DataInputStream input = new DataInputStream(new ByteArrayInputStream(file.readFully()))) {
            if (input.readInt() != FORMAT) {
                throw new IllegalArgumentException("Unsupported credential file format");
            }
            byte[] iv = readField(input, MAX_IV_BYTES);
            byte[] ciphertext = readField(input, MAX_BYTES + 1024);
            if (input.available() != 0) {
                throw new IllegalArgumentException("Unexpected trailing bytes");
            }
            Cipher cipher = Cipher.getInstance(TRANSFORMATION);
            cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(GCM_TAG_BITS, iv));
            cipher.updateAAD(AAD);
            byte[] plaintext = cipher.doFinal(ciphertext);
            try {
                return new String(plaintext, StandardCharsets.UTF_8);
            } finally {
                Arrays.fill(plaintext, (byte) 0);
            }
        }
    }

    /**
     * Verifies round-trip AndroidKeyStore encrypt/decrypt on an isolated probe file.
     * If the existing alias is permanently invalidated and no readable credential
     * exists under it, regenerates the alias once so healthy devices recover
     * without getting trapped in software compatibility mode.
     */
    static void probe(File noBackupDir, AtomicFile credentialFile) throws Exception {
        probe(noBackupDir, credentialFile, DEFAULT_KEY_ALIAS);
    }

    static void probe(File noBackupDir, AtomicFile credentialFile, String alias) throws Exception {
        AtomicFile probeFile = new AtomicFile(new File(noBackupDir, "micago_hw_credentials_probe"));
        try {
            try {
                runProbeOnce(probeFile, alias);
            } catch (Exception firstFailure) {
                if (hasReadableCredential(credentialFile, alias)) {
                    throw firstFailure;
                }
                // No valid credential depends on the broken alias: reset alias and retry once.
                getOrCreateKey(alias, true);
                runProbeOnce(probeFile, alias);
            }
        } finally {
            probeFile.delete();
        }
    }

    private static void runProbeOnce(AtomicFile probeFile, String alias) throws Exception {
        String sentinel = "hardware-storage-probe";
        byte[] plaintext = sentinel.getBytes(StandardCharsets.UTF_8);
        byte[] encoded = encryptPayload(plaintext, getOrCreateKey(alias, false));
        FileOutputStream stream = probeFile.startWrite();
        try {
            stream.write(encoded);
            probeFile.finishWrite(stream);
        } catch (Exception failure) {
            probeFile.failWrite(stream);
            throw failure;
        }
        if (!sentinel.equals(read(probeFile, alias))) {
            throw new IllegalStateException("Hardware credential probe mismatch");
        }
    }

    private static boolean hasReadableCredential(AtomicFile credentialFile, String alias) {
        if (!exists(credentialFile)) return false;
        try {
            return read(credentialFile, alias) != null;
        } catch (Exception ignored) {
            return false;
        }
    }

    private static boolean exists(AtomicFile file) {
        return file.getBaseFile().exists() || new File(file.getBaseFile() + ".bak").exists();
    }

    private static byte[] encryptPayload(byte[] plaintext, SecretKey key) throws Exception {
        Cipher cipher = Cipher.getInstance(TRANSFORMATION);
        cipher.init(Cipher.ENCRYPT_MODE, key);
        cipher.updateAAD(AAD);
        byte[] iv = cipher.getIV();
        if (iv == null || iv.length == 0 || iv.length > MAX_IV_BYTES) {
            throw new IllegalStateException("Invalid GCM IV generated by KeyStore");
        }
        byte[] ciphertext = cipher.doFinal(plaintext);
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (DataOutputStream output = new DataOutputStream(bytes)) {
            output.writeInt(FORMAT);
            output.writeInt(iv.length);
            output.write(iv);
            output.writeInt(ciphertext.length);
            output.write(ciphertext);
        }
        return bytes.toByteArray();
    }

    private static SecretKey getExistingKey(String alias) throws Exception {
        KeyStore ks = KeyStore.getInstance(KEYSTORE_PROVIDER);
        ks.load(null);
        Key key = ks.getKey(alias, null);
        return key instanceof SecretKey ? (SecretKey) key : null;
    }

    private static SecretKey getOrCreateKey(String alias, boolean forceRegenerate) throws Exception {
        KeyStore ks = KeyStore.getInstance(KEYSTORE_PROVIDER);
        ks.load(null);
        if (!forceRegenerate) {
            Key existing = ks.getKey(alias, null);
            if (existing instanceof SecretKey) {
                return (SecretKey) existing;
            }
        }
        if (ks.containsAlias(alias)) {
            ks.deleteEntry(alias);
        }
        KeyGenerator generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            KEYSTORE_PROVIDER
        );
        KeyGenParameterSpec spec = new KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build();
        generator.init(spec);
        return generator.generateKey();
    }

    private static byte[] readField(DataInputStream input, int maxSize) throws Exception {
        int size = input.readInt();
        if (size <= 0 || size > maxSize || size > input.available()) {
            throw new IllegalArgumentException("Invalid credential field length");
        }
        byte[] value = new byte[size];
        input.readFully(value);
        return value;
    }
}
