#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/tailscale" <<'CLI'
#!/bin/sh
set -eu
test "$TAILSCALE_BE_CLI" = 1
case "$*" in
    'status --json --peers=false') echo '{"BackendState":"Running","Self":{"DNSName":"mac.example.ts.net."}}' ;;
    'serve status --json')
        if test -f "$0.running"; then
            echo '{"TCP":{"443":{"HTTPS":true}},"Web":{"mac.example.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:8080"}}}}}'
        else
            echo '{}'
        fi ;;
    'serve --bg --https=443 --set-path=/ http://127.0.0.1:8080') touch "$0.running" ;;
    'serve --bg --https=443 --set-path=/ off') rm "$0.running" ;;
    *) exit 1 ;;
esac
CLI
chmod +x "$TMP/tailscale"
xcrun swiftc -parse-as-library MicaGoCompanion/Services/Tailscale.swift scripts/tests/tailscale-test.swift -o "$TMP/test"
"$TMP/test" "$TMP/tailscale"
