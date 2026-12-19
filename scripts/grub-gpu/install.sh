#!/usr/bin/env bash
# Installs the two-entry GRUB setup. Run with: sudo ~/scripts/grub-gpu/install.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
ts="$(date +%Y%m%d%H%M%S)"

echo "==> backing up current config (suffix .bak.$ts)"
cp -a /etc/default/grub "/etc/default/grub.bak.$ts"
cp -a /etc/mkinitcpio.d/linux.preset "/etc/mkinitcpio.d/linux.preset.bak.$ts"
cp -a /boot/grub/grub.cfg "/boot/grub/grub.cfg.bak.$ts"

echo "==> mkinitcpio: build hybrid + nvidia images for the current kernel"
install -m644 "$here/linux.preset" /etc/mkinitcpio.d/linux.preset
mkinitcpio -P
for img in /boot/initramfs-linux-hybrid.img /boot/initramfs-linux-nvidia.img; do
	[[ $img -nt /boot/vmlinuz-linux ]] || { echo "$img was not rebuilt, aborting" >&2; exit 1; }
done
# Old single image, no longer referenced; frees ~200M on the 1G /boot.
rm -f /boot/initramfs-linux.img

echo "==> grub: custom entries, disable 10_linux"
install -m755 "$here/09_arch_gpu" /etc/grub.d/09_arch_gpu
chmod -x /etc/grub.d/10_linux
install -Dm644 "$here/grub-keep-10_linux-disabled.hook" /etc/pacman.d/hooks/grub-keep-10_linux-disabled.hook
sed -i 's/^GRUB_DISTRIBUTOR=.*/GRUB_DISTRIBUTOR="Arch"/' /etc/default/grub
sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT="loglevel=3"/' /etc/default/grub
sed -i 's/^GRUB_DEFAULT=.*/GRUB_DEFAULT=0/' /etc/default/grub
grub-mkconfig -o /boot/grub/grub.cfg

echo "==> MUX sync service"
install -m755 "$here/gpu-mode-sync.sh" /usr/local/bin/gpu-mode-sync.sh
install -m644 "$here/gpu-mode-sync.service" /etc/systemd/system/gpu-mode-sync.service
systemctl daemon-reload
systemctl enable gpu-mode-sync.service

echo
echo "==> resulting menu:"
grep -E "^(menuentry|submenu)" /boot/grub/grub.cfg | cut -d"'" -f2 | nl
