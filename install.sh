#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RELEASE_DIR="$SCRIPT_DIR"
CLOUDINIT_SRC="$RELEASE_DIR/cloud-init/user-data"
MINIMIA_SRC="$RELEASE_DIR/minimia"

RPI_IMAGES_BASE_DEFAULT="https://mirror.sjtu.edu.cn/raspberry-pi-os-images/raspios_lite_arm64/images"
RPI_IMAGES_BASE="${RPI_IMAGES_BASE:-$RPI_IMAGES_BASE_DEFAULT}"

WORKDIR="${WORKDIR:-$RELEASE_DIR/.cache}"
mkdir -p "$WORKDIR"

require_cmd()
{
    command -v "$1" >/dev/null 2>&1 || {
        echo "missing required command: $1" >&2
        exit 1
    }
}

need_root()
{
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]
    then
        exec sudo "$0" "$@"
    fi
}

list_block_devs()
{
    lsblk -d -o NAME,SIZE,MODEL,TRAN,TYPE | sed '1s/^/DEVICE LIST:\n/'
    echo
    lsblk -p -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT | sed '1s/^/DETAILS:\n/'
    echo
}

is_dev()
{
    [[ -b "$1" ]]
}

part_path()
{
    local dev="$1"
    local n="$2"

    if [[ "$dev" =~ [0-9]$ ]]
    then
        echo "${dev}p${n}"
    else
        echo "${dev}${n}"
    fi
}

unmount_dev()
{
    local dev="$1"

    mapfile -t mps < <(lsblk -nr -o MOUNTPOINT "$dev" 2>/dev/null | awk 'NF{print}' || true)
    if (( ${#mps[@]} > 0 ))
    then
        for mp in "${mps[@]}"
        do
            umount -R "$mp" 2>/dev/null || true
        done
    fi

    mapfile -t parts < <(lsblk -nr -o NAME "$dev" 2>/dev/null | tail -n +2 || true)
    for p in "${parts[@]}"
    do
        local pdev="/dev/$p"
        mapfile -t pmps < <(lsblk -nr -o MOUNTPOINT "$pdev" 2>/dev/null | awk 'NF{print}' || true)
        for mp in "${pmps[@]}"
        do
            umount -R "$mp" 2>/dev/null || true
        done
    done
}

wipe_dev()
{
    local dev="$1"

    if command -v wipefs >/dev/null 2>&1
    then
        wipefs -a "$dev" || true
    fi

    if command -v sgdisk >/dev/null 2>&1
    then
        sgdisk --zap-all "$dev" || true
    fi

    dd if=/dev/zero of="$dev" bs=1M count=16 conv=fsync status=none || true
    sync
}

fetch_url()
{
    local url="$1"
    curl -fsSL "$url"
}

pick_latest_dir()
{
    local html
    html="$(fetch_url "$RPI_IMAGES_BASE/")"

    local latest
    latest="$(
        printf "%s" "$html" |
        grep -oE 'raspios_lite_arm64-[0-9]{4}-[0-9]{2}-[0-9]{2}/' |
        sort -u |
        sort |
        tail -n 1
    )"

    if [[ -z "${latest:-}" ]]
    then
        echo "could not detect latest directory from: $RPI_IMAGES_BASE/" >&2
        exit 1
    fi

    echo "${latest%/}"
}

pick_img_name()
{
    local dir="$1"
    local html
    html="$(fetch_url "$RPI_IMAGES_BASE/$dir/")"

    local img
    img="$(
        printf "%s" "$html" |
        grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}-raspios-[a-z0-9]+-arm64-lite\.img\.xz' |
        head -n 1
    )"

    if [[ -z "${img:-}" ]]
    then
        echo "could not find .img.xz in: $RPI_IMAGES_BASE/$dir/" >&2
        exit 1
    fi

    echo "$img"
}

download_image()
{
    local dir="$1"
    local img="$2"

    local out_xz="$WORKDIR/$img"
    local out_sha="$WORKDIR/$img.sha256"

    if [[ ! -f "$out_xz" ]]
    then
        echo "- Downloading: $RPI_IMAGES_BASE/$dir/$img" >&2
        curl -fL --progress-bar -o "$out_xz" "$RPI_IMAGES_BASE/$dir/$img"
    else
        echo "- Using cached: $out_xz" >&2
    fi

    if curl -fsSL -o "$out_sha" "$RPI_IMAGES_BASE/$dir/$img.sha256"
    then
        echo "- Verifying sha256..." >&2
        (
            cd "$WORKDIR"
            sha256sum -c "$(basename "$out_sha")" >&2
        )
    else
        echo "- sha256 not available; skipping verification" >&2
    fi

    printf "%s\n" "$out_xz"
}
decompress_xz_to_stdout()
{
    local f="$1"

    if command -v xzcat >/dev/null 2>&1
    then
        XZ_OPT= xzcat -- "$f"
        return
    fi

    XZ_OPT= xz -dc -- "$f"
}


wait_for_parts()
{
    local dev="$1"
    local p1
    local p2
    p1="$(part_path "$dev" 1)"
    p2="$(part_path "$dev" 2)"

    for _ in {1..60}
    do
        if [[ -b "$p1" && -b "$p2" ]]
        then
            return 0
        fi
        udevadm settle 2>/dev/null || true
        sleep 0.25
    done

    echo "timed out waiting for partitions: $p1 $p2" >&2
    exit 1
}

mount_parts()
{
    local dev="$1"

    local p1
    local p2
    p1="$(part_path "$dev" 1)"
    p2="$(part_path "$dev" 2)"

    local mnt
    mnt="$(mktemp -d -t minimia.XXXXXX)"
    local boot="$mnt/boot"
    local root="$mnt/root"
    mkdir -p "$boot" "$root"

    mount "$p1" "$boot"
    mount "$p2" "$root"

    echo "$boot|$root|$mnt"
}

validate_release()
{
    [[ -f "$CLOUDINIT_SRC" ]] || { echo "missing: $CLOUDINIT_SRC" >&2; exit 1; }
    [[ -d "$MINIMIA_SRC" ]] || { echo "missing: $MINIMIA_SRC" >&2; exit 1; }

    local req=(
        "fw-start.sh"
        "fw-stop.sh"
        "mia_ip.txt"
        "mia_ports.txt"
        "minimia_connect.service"
        "minimia_connect.sh"
        "minimia.service"
        "tailscale_login.sh"
    )

    for f in "${req[@]}"
    do
        [[ -f "$MINIMIA_SRC/$f" ]] || { echo "missing: $MINIMIA_SRC/$f" >&2; exit 1; }
    done
}

copy_payload()
{
    local boot="$1"
    local root="$2"

    echo "- Copying cloud-init user-data -> boot partition"
    install -D -m 0600 "$CLOUDINIT_SRC" "$boot/user-data"

    echo "- Copying minimia payload -> /usr/bin/minimia"
    install -d -m 0755 "$root/usr/bin/minimia"
    rsync -a --delete "$MINIMIA_SRC/" "$root/usr/bin/minimia/"

    echo "- Copying root bashrc -> /root/.bashrc"
    install -o root -g root -m 0644 "$RELEASE_DIR/.bashrc" "$root/root/.bashrc"

    chmod 0755 "$root/usr/bin/minimia/"*.sh 2>/dev/null || true
    if [[ -f "$root/usr/bin/minimia/minimiad" ]]
    then
        chmod 0755 "$root/usr/bin/minimia/minimiad"
    fi

    chmod 0644 "$root/usr/bin/minimia/"*.service 2>/dev/null || true
    chmod 0644 "$root/usr/bin/minimia/"*.txt 2>/dev/null || true
}

validate_target()
{
    local boot="$1"
    local root="$2"

    [[ -f "$boot/user-data" ]] || { echo "boot: user-data not found" >&2; exit 1; }
    [[ -d "$root/usr/bin/minimia" ]] || { echo "root: /usr/bin/minimia not found" >&2; exit 1; }

    local req=(
        "fw-start.sh"
        "fw-stop.sh"
        "mia_ip.txt"
        "mia_ports.txt"
        "minimia_connect.service"
        "minimia_connect.sh"
        "minimia.service"
        "tailscale_login.sh"
    )

    for f in "${req[@]}"
    do
        [[ -f "$root/usr/bin/minimia/$f" ]] || { echo "root: missing /usr/bin/minimia/$f" >&2; exit 1; }
    done
}

main()
{
    require_cmd lsblk
    require_cmd curl
    require_cmd dd
    require_cmd xz
    require_cmd rsync
    require_cmd sha256sum
    require_cmd mount
    require_cmd umount

    validate_release

    echo "minimia installer"
    echo "- Using images base: $RPI_IMAGES_BASE"
    echo

    list_block_devs

    read -r -p "Enter target device (example /dev/sda or /dev/mmcblk0): " DEV
    if ! is_dev "$DEV"
    then
        echo "not a block device: $DEV" >&2
        exit 1
    fi

    echo
    echo "WARNING: THIS WILL ERASE: $DEV"
    read -r -p "Type the device path again to confirm: " DEV2
    if [[ "$DEV2" != "$DEV" ]]
    then
        echo "confirmation mismatch; aborting" >&2
        exit 1
    fi

    echo "- Unmounting anything on $DEV..."
    unmount_dev "$DEV"

    echo "- Wiping signatures..."
    wipe_dev "$DEV"

    echo "- Finding latest Raspberry Pi OS Lite (arm64)..."
    latest_dir="$(pick_latest_dir)"
    img_name="$(pick_img_name "$latest_dir")"
    echo "- Latest: $latest_dir / $img_name"

    img_xz="$(download_image "$latest_dir" "$img_name")"

    echo "- Writing image to $DEV (this can take a while)..."
    decompress_xz_to_stdout "$img_xz" | dd of="$DEV" bs=4M conv=fsync
    sync

    if command -v partprobe >/dev/null 2>&1
    then
        partprobe "$DEV" || true
    fi
    udevadm settle 2>/dev/null || true

    echo "- Waiting for partitions..."
    wait_for_parts "$DEV"

    echo "- Mounting partitions..."
    mp="$(mount_parts "$DEV")"
    boot="${mp%%|*}"
    rest="${mp#*|}"
    root="${rest%%|*}"
    mnt="${mp##*|}"

    trap 'sync; umount -R "$boot" 2>/dev/null || true; umount -R "$root" 2>/dev/null || true; rm -rf "$mnt" 2>/dev/null || true' EXIT

    copy_payload "$boot" "$root"

    echo "- Validating target..."
    validate_target "$boot" "$root"

    echo "- Sync + unmount..."
    sync
    umount "$boot"
    umount "$root"
    rm -rf "$mnt"
    trap - EXIT

    echo "DONE."
    echo "You can now eject $DEV safely."
}

need_root "$@"
main "$@"
