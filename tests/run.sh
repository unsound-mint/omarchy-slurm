#!/bin/bash
# Needs qmltestrunner from Qt 6 and the QtTest QML module. Uses no cluster, network or
# Omarchy: ssh, squeue and sacct are replaced by functions of this script.
set -euo pipefail
cd "$(dirname "$0")/.."
runner=$(command -v qmltestrunner6 || command -v /usr/lib/qt6/bin/qmltestrunner || command -v qmltestrunner)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

QT_QPA_PLATFORM=offscreen QML_XHR_ALLOW_FILE_READ=1 \
  "$runner" -import tests/stubs -input tests/tst_accounting.qml 2>&1 | tee "$tmp/log" | grep -v 'ARG '

mapfile -t query < <(sed -n 's/.*ARG //p' "$tmp/log")
mkdir "$tmp/bin"
# The real ssh hands the remote command to a shell on the cluster.
printf '#!/bin/sh\n[ "$FAKE" = down ] && exit 255\nfor last; do :; done\nexec sh -c "$last"\n' > "$tmp/bin/ssh"
printf '#!/bin/sh\n[ "$FAKE" = noqueue ] && exit 1\necho "200|train|RUNNING"\n' > "$tmp/bin/squeue"
cat > "$tmp/bin/sacct" <<'SACCT'
#!/bin/sh
case "$FAKE" in
  empty) ;;
  refused) echo "Problem talking to the database" >&2; exit 1 ;;
  partial) echo "1|a|COMPLETED"; exit 1 ;;
  hang) exec sleep 60 ;;
  *) echo "1|a|COMPLETED" ;;
esac
SACCT
chmod +x "$tmp"/bin/*

expect() {
  local got
  got=$(FAKE=$1 PATH="$tmp/bin:$PATH" "${query[@]}" 2>/dev/null | paste -sd' ') || true
  if [[ $got != "$2" ]]; then
    echo "FAIL   : query with $1: got '$got', expected '$2'"
    exit 1
  fi
  echo "PASS   : query with $1"
}
expect finished "200|train|RUNNING @@SACCT 1|a|COMPLETED @@OK @@END"
expect empty "200|train|RUNNING @@SACCT @@OK @@END"
expect refused "200|train|RUNNING @@SACCT @@END"
expect partial "200|train|RUNNING @@SACCT 1|a|COMPLETED @@END"
expect hang "200|train|RUNNING @@SACCT @@END"
expect noqueue ""
expect down ""
