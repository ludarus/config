#!/usr/bin/env bash
# Runs at boot. Makes the firmware GPU MUX (legion hybrid mode) match the GRUB
# entry that was picked (gpumode=igpu|dgpu on the kernel cmdline). The MUX only
# changes after a reboot, so on a mismatch: set it, tell GRUB to boot the
# matching entry once, and reboot.
#
# Loop safety: only a boot that is NOT a follow-up to one of our own automatic
# reboots may flip the MUX. If the follow-up boot lands on the wrong entry
# (one-shot GRUB entry lost, key pressed during the auto reboot, ...), the MUX
# is left alone and we reboot into the entry that matches it. Automatic
# reboots are capped at MAX_AUTO_REBOOTS in a row.
set -u

STATE=/var/lib/gpu-mode-sync/pending # "<mode the MUX was set to> <auto reboots so far>"
MAX_AUTO_REBOOTS=2

log() { echo "$*"; }
die() { echo "$*" >&2; exit 1; }

entry_for() { [[ $1 == igpu ]] && echo arch-igpu || echo arch-dgpu; }

auto_reboot() { # $1 grub entry, $2 MUX mode, $3 reboot count
	mkdir -p "$(dirname "$STATE")"
	echo "$2 $3" >"$STATE"
	if ! grub-reboot "$1"; then
		rm -f "$STATE"
		die "grub-reboot $1 failed, not rebooting"
	fi
	sync
	systemctl --no-block reboot
	exit 0
}

want=""
for arg in $(</proc/cmdline); do
	case "$arg" in gpumode=*) want="${arg#gpumode=}" ;; esac
done
[[ $want == igpu || $want == dgpu ]] || { log "no gpumode= on cmdline, nothing to do"; exit 0; }

status="$(legion_cli hybrid-mode-status 2>/dev/null | tail -n1)"
case "$status" in
True) have=igpu ;;
False) have=dgpu ;;
*) die "could not read hybrid mode status (got '$status'), not touching anything" ;;
esac

if [[ $have == "$want" ]]; then
	log "hybrid mode already matches $want"
	rm -f "$STATE"
	exit 0
fi

if [[ -f $STATE ]]; then
	read -r set_mode count <"$STATE" || true
	[[ $count =~ ^[0-9]+$ ]] || count=$MAX_AUTO_REBOOTS
	if ((count >= MAX_AUTO_REBOOTS)); then
		rm -f "$STATE"
		die "already did $count automatic reboots in a row and still mismatched (MUX=$have, entry=$want); giving up"
	fi
	if [[ $set_mode != "$have" ]]; then
		rm -f "$STATE"
		die "MUX was set to $set_mode last boot but reads $have; giving up"
	fi
	# The MUX is where the last real choice put it; the entry is what's wrong.
	log "follow-up boot landed on $want but MUX is $have: rebooting into $(entry_for "$have") without touching the MUX"
	auto_reboot "$(entry_for "$have")" "$have" $((count + 1))
fi

log "MUX mismatch (MUX=$have, wanted $want): switching and rebooting"
if [[ $want == igpu ]]; then
	legion_cli hybrid-mode-enable || die "legion_cli hybrid-mode-enable failed"
else
	legion_cli hybrid-mode-disable || die "legion_cli hybrid-mode-disable failed"
fi
auto_reboot "$(entry_for "$want")" "$want" 1
