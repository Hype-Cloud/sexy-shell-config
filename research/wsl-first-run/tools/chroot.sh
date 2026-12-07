#!/bin/bash
# chroot.sh ROOT CMD... : run CMD in ROOT with proc/sys/dev and the host's DNS.
r=$1; shift
mountpoint -q "$r/proc" || mount -t proc proc "$r/proc"
mountpoint -q "$r/dev" || mount --rbind /dev "$r/dev"
mountpoint -q "$r/sys" || mount --rbind /sys "$r/sys"
cp -L /etc/resolv.conf "$r/etc/resolv.conf" 2>/dev/null || true
exec chroot "$r" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin TERM=xterm HOME=/root http_proxy="${http_proxy:-${HTTPS_PROXY:-}}" https_proxy="${https_proxy:-}" HTTP_PROXY="${HTTP_PROXY:-}" HTTPS_PROXY="${HTTPS_PROXY:-}" "$@"
