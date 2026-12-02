#!/usr/bin/env bash
#
# NVME PARTITION MANAGER
# ARCH + WINDOWS 11 + BATOCERA
# GPT / UEFI
#
# ATENCAO: APAGA TODO O DISCO!

set -Eeuo pipefail

trap 'echo "ERRO na linha $LINENO. Operacao interrompida."' ERR

[[ $EUID -eq 0 ]] || {
    echo "Execute como root."
    exit 1
}

for cmd in sgdisk wipefs mkfs.fat mkfs.ext4 \
           blockdev lsblk blkid partprobe udevadm swapon; do
    command -v "$cmd" >/dev/null || {
        echo "Comando ausente: $cmd"
        exit 1
    }
done

[[ -d /sys/firmware/efi/efivars ]] || {
    echo "Inicialize o Arch ISO em modo UEFI."
    exit 1
}

echo "======================================"
echo "       NVME PARTITION MANAGER"
echo "======================================"

lsblk -d -o NAME,SIZE,MODEL

read -rp "Disco [/dev/nvme0n1]: " DISK
DISK=${DISK:-/dev/nvme0n1}

[[ -b "$DISK" ]] || {
    echo "Dispositivo inexistente."
    exit 1
}

[[ "$(lsblk -dn -o TYPE "$DISK")" == "disk" ]] || {
    echo "Selecione um disco inteiro."
    exit 1
}

SIZE=$(blockdev --getsize64 "$DISK")

(( SIZE >= 400 * 1024 * 1024 * 1024 )) || {
    echo "Capacidade insuficiente para este layout."
    exit 1
}

if lsblk -nrpo MOUNTPOINTS "$DISK" |
   grep -qE '^/'; then
    echo "Existem particoes montadas."
    exit 1
fi

mapfile -t PARTS < <(
    lsblk -nrpo NAME "$DISK" | tail -n +2
)

for part in "${PARTS[@]}"; do
    if swapon --noheadings --raw --output=NAME |
       grep -Fxq "$part"; then
        echo "Swap ativo em $part. Desative antes."
        exit 1
    fi
done

echo
echo "DISCO SELECIONADO:"
lsblk -d -o NAME,SIZE,MODEL,SERIAL "$DISK"

echo
echo "ATENCAO: TODOS OS DADOS SERAO DESTRUIDOS!"
read -rp "Digite APAGAR para confirmar: " CONFIRM

[[ "$CONFIRM" == "APAGAR" ]] || {
    echo "Operacao cancelada."
    exit 1
}

if [[ "$DISK" =~ [0-9]$ ]]; then
    PART="${DISK}p"
else
    PART="$DISK"
fi

P1="${PART}1"
P2="${PART}2"
P3="${PART}3"
P4="${PART}4"
P5="${PART}5"
P6="${PART}6"

echo
echo "Limpando assinaturas anteriores..."

wipefs --all --force "$DISK"
sgdisk --zap-all "$DISK"

echo
echo "Criando tabela GPT..."

sgdisk --clear \
    --new=1:0:+1G \
    --typecode=1:EF00 \
    --change-name=1:EFI \
    --new=2:0:+100G \
    --typecode=2:8300 \
    --change-name=2:ARCH \
    --new=3:0:+255G \
    --typecode=3:8300 \
    --change-name=3:SHARE \
    --new=4:0:+10G \
    --typecode=4:0700 \
    --change-name=4:BATOCERA \
    --new=5:0:+16M \
    --typecode=5:0C01 \
    --change-name=5:WINDOWS_MSR \
    --new=6:0:0 \
    --typecode=6:0700 \
    --change-name=6:WINDOWS \
    "$DISK"

sgdisk --verify "$DISK"

partprobe "$DISK"
udevadm settle
sleep 2

for part in "$P1" "$P2" "$P3" "$P4" "$P5" "$P6"; do
    [[ -b "$part" ]] || {
        echo "Particao nao encontrada: $part"
        exit 1
    }
done

echo
echo "Formatando EFI..."
mkfs.fat -F32 -n EFI "$P1"

echo "Formatando ARCH..."
mkfs.ext4 -F -L ARCH "$P2"

echo "Formatando SHARE..."
mkfs.ext4 -F -L SHARE "$P3"

echo "Formatando BATOCERA..."
mkfs.fat -F32 -n BATOCERA "$P4"

# P5: Microsoft Reserved (MSR)
# Sem sistema de arquivos.

# P6: Windows 11
# Sem formatacao. Windows instalara NTFS.

echo
echo "======================================"
echo "       PARTICIONAMENTO CONCLUIDO"
echo "======================================"

lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTLABEL,PARTTYPE "$DISK"

echo
echo "EFI:      $P1"
echo "ARCH:     $P2"
echo "SHARE:    $P3"
echo "BATOCERA: $P4"
echo "MSR:      $P5"
echo "WINDOWS:  $P6"

echo
echo "Proxima etapa:"
echo "1. Instalar Windows exclusivamente na P6."
echo "2. Restaurar o Batocera na P4."
echo "3. Restaurar os dados do SHARE."
echo "4. Inicializar pelo Arch ISO."
echo "5. Executar arch.sh."

echo
echo "Nao exclua nem formate a EFI durante"
echo "a instalacao do Windows."

echo "======================================"
