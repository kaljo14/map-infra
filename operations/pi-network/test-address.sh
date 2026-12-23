#!/bin/sh
set -eu
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$(dirname "$0")"
sed "s|^state=.*|state=$dir/address|" k3s-address > "$dir/check"
cd "$dir"
export PATH="$dir:$PATH"
cat >ip <<'SH'
#!/bin/sh
case "$*" in
    *route*) [ -z "${OFFLINE:-}" ] && echo 'default via 192.0.2.1 dev eth0' ;;
    *) echo "1: eth0 inet $(cat current)/24 scope global eth0" ;;
esac
SH
cat >systemctl <<'SH'
#!/bin/sh
case "$1" in
    is-active) [ -z "${STOPPED:-}" ] ;;
    try-restart) echo "$*" >> restarts ;;
    *) exit 1 ;;
esac
SH
cat >sleep <<'SH'
#!/bin/sh
if [ -n "${FLAP:-}" ]; then echo 192.0.2.2 >current; fi
SH
chmod +x ip systemctl sleep
echo 192.0.2.2 >current
sh check record
sh check check
echo 192.0.2.3 >current
OFFLINE=1 sh check check
STOPPED=1 sh check check
FLAP=1 sh check check
test ! -e restarts
echo 192.0.2.3 >current
sh check check
sh check record
sh check check
test "$(cat restarts)" = 'try-restart --no-block k3s.service'
