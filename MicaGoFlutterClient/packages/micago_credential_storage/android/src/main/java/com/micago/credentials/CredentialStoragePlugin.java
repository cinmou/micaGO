package com.micago.credentials;

import android.content.Context;
import android.util.AtomicFile;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMethodCodec;
import java.io.File;

/** Hardware KeyStore and optional software fallback credential storage. */
public final class CredentialStoragePlugin implements FlutterPlugin {
    private static final Object LOCK = new Object();
    private MethodChannel softwareChannel;
    private MethodChannel hardwareChannel;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        Context context = binding.getApplicationContext();
        io.flutter.plugin.common.BinaryMessenger.TaskQueue queue =
            binding.getBinaryMessenger().makeBackgroundTaskQueue();
        softwareChannel = new MethodChannel(
            binding.getBinaryMessenger(),
            "micago/software_credentials",
            StandardMethodCodec.INSTANCE,
            queue
        );
        softwareChannel.setMethodCallHandler((call, result) -> {
            synchronized (LOCK) {
                try {
                    AtomicFile file = new AtomicFile(new File(context.getNoBackupFilesDir(), "micago_credentials_v1"));
                    switch (call.method) {
                        case "read": result.success(SoftwareCredentialFile.read(file)); break;
                        case "write":
                            if (!(call.arguments instanceof String)) throw new IllegalArgumentException();
                            SoftwareCredentialFile.write(file, (String) call.arguments);
                            result.success(null); break;
                        case "delete": file.delete(); result.success(null); break;
                        case "probe":
                            AtomicFile probe = new AtomicFile(new File(context.getNoBackupFilesDir(), "micago_credentials_probe"));
                            try {
                                SoftwareCredentialFile.write(probe, "storage-probe");
                                if (!"storage-probe".equals(SoftwareCredentialFile.read(probe))) throw new IllegalStateException();
                            } finally { probe.delete(); }
                            result.success(null); break;
                        default: result.notImplemented();
                    }
                } catch (Exception failure) {
                    // Platform exception details must never contain credential/key bytes.
                    result.error("credential_storage_failed", "Credential storage is unavailable.", null);
                }
            }
        });
        hardwareChannel = new MethodChannel(
            binding.getBinaryMessenger(),
            "micago/hardware_credentials",
            StandardMethodCodec.INSTANCE,
            queue
        );
        hardwareChannel.setMethodCallHandler((call, result) -> {
            synchronized (LOCK) {
                try {
                    File dir = context.getNoBackupFilesDir();
                    AtomicFile file = new AtomicFile(new File(dir, "micago_hw_credentials_v1"));
                    switch (call.method) {
                        case "read": result.success(HardwareCredentialFile.read(file)); break;
                        case "write":
                            if (!(call.arguments instanceof String)) throw new IllegalArgumentException();
                            HardwareCredentialFile.write(file, (String) call.arguments);
                            result.success(null); break;
                        case "delete": file.delete(); result.success(null); break;
                        case "probe":
                            HardwareCredentialFile.probe(dir, file);
                            result.success(null); break;
                        default: result.notImplemented();
                    }
                } catch (Exception failure) {
                    result.error("hardware_credential_storage_failed", "Hardware credential storage is unavailable.", null);
                }
            }
        });
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        if (softwareChannel != null) {
            softwareChannel.setMethodCallHandler(null);
            softwareChannel = null;
        }
        if (hardwareChannel != null) {
            hardwareChannel.setMethodCallHandler(null);
            hardwareChannel = null;
        }
    }
}
