#!/usr/bin/env bash
#
# ARCH SUCKLESS - BASE INSTALLER
# UEFI / GRUB / NETWORKMANAGER
# /home = SHARE
#
# Executar pelo Arch Linux ISO.
# Nao formata nenhuma particao.

set -Eeuo pipefail

trap 'echo "ERRO na linha $LINENO. Instalacao interrompida."' ERR

[[ $EUID -eq 0 ]] || {
    echo "Execute como root."
    exit 1
}

[[ -d /sys/firmware/efi/efivars ]] || {
    echo "Inicialize o Arch ISO em modo UEFI."
    exit 1
}

for cmd in pacstrap genfstab arch-chroot blkid mount umount; do
    command -v "$cmd" >/dev/null || {
        echo "Comando ausente: $cmd"
        exit 1
    }
done

for label in EFI ARCH SHARE; do
    blkid -L "$label" >/dev/null 2>&1 || {
        echo "Particao $label nao encontrada."
        exit 1
    }
done

EFI=$(blkid -L EFI)
ROOT=$(blkid -L ARCH)
HOME_PART=$(blkid -L SHARE)

[[ "$(blkid -s TYPE -o value "$EFI")" == "vfat" ]] || {
    echo "EFI nao esta em FAT32."
    exit 1
}

[[ "$(blkid -s TYPE -o value "$ROOT")" == "ext4" ]] || {
    echo "ARCH nao esta em ext4."
    exit 1
}

[[ "$(blkid -s TYPE -o value "$HOME_PART")" == "ext4" ]] || {
    echo "SHARE nao esta em ext4."
    exit 1
}

echo "======================================"
echo "       ARCH SUCKLESS INSTALLER"
echo "======================================"

lsblk -f

read -rp "Hostname [arch-suckless]: " HOSTNAME
HOSTNAME=${HOSTNAME:-arch-suckless}

read -rp "Usuario [guilherme]: " USERNAME
USERNAME=${USERNAME:-guilherme}

read -rp "Timezone [America/Sao_Paulo]: " TZ
TZ=${TZ:-America/Sao_Paulo}

[[ "$USERNAME" =~ ^[a-z_][a-z0-9_-]*$ ]] || {
    echo "Usuario invalido."
    exit 1
}

[[ "$HOSTNAME" =~ ^[a-zA-Z0-9-]+$ ]] || {
    echo "Hostname invalido."
    exit 1
}

echo
echo "Configuracao:"
echo "EFI:   $EFI"
echo "ROOT:  $ROOT"
echo "HOME:  $HOME_PART"
echo
echo "Windows sera preservado na EFI."
echo
read -rp "Digite INSTALAR para continuar: " CONFIRM

[[ "$CONFIRM" == "INSTALAR" ]] || {
    echo "Cancelado."
    exit 1
}

mkdir -p /mnt

mount "$ROOT" /mnt

mkdir -p /mnt/boot /mnt/home

mount "$EFI" /mnt/boot
mount "$HOME_PART" /mnt/home

# Confirma que o Windows foi instalado anteriormente.

if ! find /mnt/boot/EFI -iname bootmgfw.efi \
    -print -quit 2>/dev/null | grep -q .; then
    echo "Windows Boot Manager nao encontrado na EFI."
    echo "Verifique a instalacao do Windows antes de continuar."
    umount -R /mnt
    exit 1
fi

echo
echo "Instalando Arch Linux..."

pacstrap -K /mnt \
    base \
    linux \
    linux-firmware \
    intel-ucode \
    grub \
    efibootmgr \
    os-prober \
    networkmanager \
    sudo \
    git \
    base-devel \
    vim \
    nano \
    curl \
    wget \
    less \
    which \
    bash-completion \
    man-db \
    man-pages \
    texinfo \
    gptfdisk \
    dosfstools \
    e2fsprogs \
    ntfs-3g

echo
echo "Gerando fstab..."

genfstab -U /mnt > /mnt/etc/fstab

echo
echo "Configurando sistema..."

arch-chroot /mnt /usr/bin/env \
    HOSTNAME="$HOSTNAME" \
    USERNAME="$USERNAME" \
    TZ="$TZ" \
    /bin/bash -s <<'CHROOT'

set -Eeuo pipefail

ln -sf "/usr/share/zoneinfo/$TZ" /etc/localtime

hwclock --systohc

sed -i 's/^#pt_BR.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/' \
    /etc/locale.gen

locale-gen

cat <<'LOCALE' > /etc/locale.conf
LANG=pt_BR.UTF-8
LOCALE

echo "$HOSTNAME" > /etc/hostname

cat <<'HOSTS' > /etc/hosts
127.0.0.1 localhost
::1 localhost
127.0.1.1 arch-suckless.localdomain arch-suckless
HOSTS

# Corrige o hostname na terceira linha.

sed -i "s/arch-suckless.localdomain/$HOSTNAME.localdomain/; s/arch-suckless$/$HOSTNAME/" \
    /etc/hosts

# Usuario comum.

useradd -M -G wheel -s /bin/bash "$USERNAME"

install -d -o "$USERNAME" -g "$USERNAME" \
    "/home/$USERNAME"

# SUDO.

cat <<'SUDO' > /etc/sudoers.d/10-wheel
%wheel ALL=(ALL:ALL) ALL
SUDO

chmod 440 /etc/sudoers.d/10-wheel

visudo -cf /etc/sudoers.d/10-wheel

# NETWORKMANAGER.

systemctl enable NetworkManager

# GRUB / WINDOWS.

if grep -q '^#GRUB_DISABLE_OS_PROBER=' /etc/default/grub; then
    sed -i 's/^#GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' \
        /etc/default/grub
elif ! grep -q '^GRUB_DISABLE_OS_PROBER=' /etc/default/grub; then
    echo 'GRUB_DISABLE_OS_PROBER=false' >> /etc/default/grub
else
    sed -i 's/^GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' \
        /etc/default/grub
fi

grub-install \
    --target=x86_64-efi \
    --efi-directory=/boot \
    --bootloader-id=Arch \
    --recheck

mkinitcpio -P

grub-mkconfig -o /boot/grub/grub.cfg

CHROOT

echo
echo "Defina a senha do root:"
arch-chroot /mnt passwd

echo
echo "Defina a senha do usuario $USERNAME:"
arch-chroot /mnt passwd "$USERNAME"

echo
echo "======================================"
echo "       INSTALACAO CONCLUIDA"
echo "======================================"

lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS

echo
echo "ROOT:  ARCH"
echo "HOME:  SHARE"
echo "BOOT:  EFI"
echo
echo "GRUB instalado."
echo "NetworkManager habilitado."
echo "Usuario configurado."
echo
echo "Desmontando..."

umount -R /mnt

echo
echo "Reinicie e remova o pendrive."
echo "======================================"
