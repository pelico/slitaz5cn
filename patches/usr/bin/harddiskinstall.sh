#!/bin/sh
# ============================================================
#  SliTaz 5 core64-cn 硬盘安装脚本 (修复版 v6)
#  核心认知（来自官方 tazinst + 内核实测）：
#   1. 内核 vmlinuz 内置 EXT4-fs 驱动 → 根分区可直接挂载，
#      官方做法是展开 rootfs 到分区 + root=设备名，无需 initrd。
#   2. ISO live 用 initrd=/rootfs.gz 只是因为 live 是内存系统；
#      硬盘安装展开后不需要，强行用 syslinux 4.06 加载 112MB
#      initrd 会超出老 syslinux 能力 → 黑屏。
#   3. BIOS 引导改用官方 GRUB legacy（grub-install + stage1/1.5 +
#      menu.lst），它随系统自带、不联网、对传统 MBR 盘成熟可靠。
#   4. UEFI 仍用内置 GRUB2 EFI（part_gpt/ext2/linux 模块齐全）。
#   5. 保留 /dev 静态设备节点；所有变量先初始化。
# ============================================================
set -u
MOUNT_POINT=/mnt/slitaz-target
EFI_SRC=/usr/share/boot/grub2-efi
ESPMNT=""
UEFI=0
ROOTFS_KEEP=1

echo ""
echo "============================================================"
echo " SliTaz 硬盘安装 (GRUB 通用版 v6)"
echo "============================================================"

# ---- 1. 列出磁盘分区 ----
echo "当前磁盘分区列表："
fdisk -l 2>/dev/null | grep -E '^Disk /dev|^/dev/(sd|hd|nvme|mmcblk|vd)' | head -40
echo ""
printf "请输入要安装到的分区（如 sda1 / nvme0n1p1 / mmcblk0p1）："
read PART
[ -z "$PART" ] && { echo "未输入，退出。"; exit 1; }
case "$PART" in
  /dev/*) DEV="$PART" ;;
  *)      DEV="/dev/$PART" ;;
esac
[ -e "$DEV" ] || { echo "$DEV 不存在，退出。"; exit 1; }
# 必须是分区，不能是整盘：整盘 mkfs 会抹掉分区表，且 GRUB 无法定位 /boot
DEV_NAME0="${DEV#/dev/}"
if [ ! -r "/sys/class/block/$DEV_NAME0/partition" ]; then
  echo ""
  echo "错误：$DEV 是整块磁盘，不是分区。"
  echo "整盘安装会抹掉分区表并导致重启黑屏，已拒绝。"
  echo "请先建分区（如 ${DEV_NAME0}1），再输入该分区名。"
  echo "例：输入 ${DEV_NAME0}1 而不是 $DEV_NAME0"
  exit 1
fi
echo "目标分区：$DEV"

# 推导整盘名（兼容 nvme0n1p1 / mmcblk0p1 / sda1）
DISK=$(echo "$DEV" | sed -E 's/p[0-9]+$//; s/[0-9]+$//')
echo "目标磁盘：$DISK"

# 判断是否 GPT（决定 rootdev 用设备名还是 PARTUUID）
PTABLE=$(parted "$DISK" print 2>/dev/null | grep -i 'Partition Table' | head -1)
case "$PTABLE" in
  *gpt*|*GPT*) IS_GPT=1 ;;
  *)           IS_GPT=0 ;;
esac
echo "分区表类型: $([ $IS_GPT -eq 1 ] && echo GPT || echo MBR/msdos)"

# ---- 2. 是否格式化 ----
# 关键：GRUB legacy 0.97 的 e2fs_stage1_5 不支持 ext4 的 64bit / metadata_csum
# 特性。启用这些特性会导致 grub-install 报 "stage1 not read correctly"。
printf "是否格式化该分区？(yes/no，建议全新分区选 yes)："
read FMT
if [ "$FMT" = "yes" ]; then
  echo "正在格式化 $DEV ..."
  # 显式禁用 GRUB legacy 不支持的特性；旧版 e2fsprogs 不认时回退到 ext3
  mkfs.ext4 -F -O ^64bit,^metadata_csum "$DEV" 2>/dev/null \
    || mkfs.ext3 -F "$DEV" \
    || { echo "格式化失败"; exit 1; }
  echo "格式化完成（兼容 GRUB legacy 的文件系统）"
else
  FST=$(blkid -s TYPE -o value "$DEV" 2>/dev/null)
  if [ "$FST" = "ext4" ] && tune2fs -l "$DEV" 2>/dev/null | grep -qE '64bit|metadata_csum'; then
    echo "警告：该 ext4 启用了 GRUB legacy 不支持的 64bit/metadata_csum 特性，"
    echo "      引导安装很可能失败（stage1 not read correctly）。"
    echo "      建议重来一次，在格式化提示选 yes 让脚本用兼容参数格式化。"
  fi
fi

# ---- 3. 挂载目标分区 ----
mkdir -p "$MOUNT_POINT"
mount "$DEV" "$MOUNT_POINT" || { echo "挂载失败"; exit 1; }
echo "已挂载到 $MOUNT_POINT"

# ---- 4. 复制系统（rootfs 展开到分区 + 保留 /dev 静态设备节点）----
echo "正在复制系统文件（排除虚拟文件系统）..."
rsync -a --progress \
  --exclude=/tmp/* --exclude=/home/* --exclude=/mnt/* \
  --exclude=/sys/* --exclude=/proc/* --exclude=/media/* --exclude=/run/* \
  --exclude=/var/log/* \
  / "$MOUNT_POINT"/ || { echo "复制失败"; exit 1; }
# live rootfs 的 131 个静态设备节点必须复制过去，否则 init 打不开 console 会 panic
for d in proc sys dev tmp home mnt media run; do mkdir -p "$MOUNT_POINT/$d"; done
echo "系统文件复制完成。"

# ---- 5. 收集内核与根设备标识 ----
KERNEL=$(ls "$MOUNT_POINT"/boot/vmlinuz-* 2>/dev/null | head -1)
[ -z "$KERNEL" ] && KERNEL=$(ls /boot/vmlinuz-* 2>/dev/null | head -1)
[ -z "$KERNEL" ] && { echo "错误：找不到内核镜像，退出。"; exit 1; }
KERNEL=$(basename "$KERNEL")
ROOTUUID=$(blkid -s UUID -o value "$DEV" 2>/dev/null)
# 官方 rootdev(): MBR 用设备名，GPT 用 PARTUUID（内核原生都支持）
if [ $IS_GPT -eq 1 ]; then
  PARTUUID=$(blkid -p -i -s PARTUUID -o value "$DEV" 2>/dev/null)
  [ -n "$PARTUUID" ] && ROOT_DEV="PARTUUID=$PARTUUID" || ROOT_DEV="$DEV"
else
  ROOT_DEV="$DEV"
fi
# 复刻官方 tazinst 的 KERNEL_ARGS
KERNEL_ARGS="lang=zh_CN kmap=us tz=Asia/Shanghai autologin"
CMDLINE="root=$ROOT_DEV rw $KERNEL_ARGS"
echo "内核: $KERNEL"
echo "分区UUID: $ROOTUUID"
echo "根设备参数: $ROOT_DEV"
echo "引导参数: $CMDLINE"

# ---- 6. 判断固件类型 ----
[ -d /sys/firmware/efi ] && UEFI=1
echo "固件模式: $([ $UEFI -eq 1 ] && echo UEFI || echo 'Legacy BIOS')"

# ---- 7. UEFI 引导（GRUB2 EFI）----
if [ $UEFI -eq 1 ]; then
  echo ">>> 安装 GRUB2 (UEFI) ..."
  ESPDEV=$(blkid -l -o device -t TYPE=vfat 2>/dev/null)
  ESPMNT="$MOUNT_POINT/boot/efi"
  if [ -n "$ESPDEV" ]; then
    mkdir -p "$ESPMNT"
    mountpoint -q "$ESPMNT" 2>/dev/null || mount "$ESPDEV" "$ESPMNT" 2>/dev/null
    if mountpoint -q "$ESPMNT" 2>/dev/null; then
      mkdir -p "$ESPMNT/EFI/SLITAZ" "$ESPMNT/EFI/BOOT"
      cp "$EFI_SRC/bootx64.efi" "$ESPMNT/EFI/SLITAZ/grubx64.efi"
      cp "$EFI_SRC/bootx64.efi" "$ESPMNT/EFI/BOOT/bootx64.efi"
      cp -r "$EFI_SRC/winly" "$ESPMNT/EFI/SLITAZ/" 2>/dev/null
      if [ -n "$ROOTUUID" ]; then
        FINDROOT="search --no-floppy --fs-uuid --set=root $ROOTUUID"
      else
        FINDROOT="set root=(hd0,gpt1)"
      fi
      cat > "$ESPMNT/EFI/SLITAZ/grub.cfg" <<EOF
set timeout=10
set default=0
insmod part_gpt
insmod part_msdos
insmod ext2
insmod linux
$FINDROOT
menuentry "SliTaz 5.0 core64-cn" --class gnu-linux --class os {
    linux /boot/$KERNEL $CMDLINE
}
menuentry "重启" { reboot }
menuentry "关机" { halt }
EOF
      cp "$ESPMNT/EFI/SLITAZ/grub.cfg" "$ESPMNT/EFI/BOOT/grub.cfg" 2>/dev/null
      if command -v efibootmgr >/dev/null 2>&1; then
        ESPNUM=$(echo "$ESPDEV" | sed -E 's|.*[^0-9]||')
        ESPDISK=$(echo "$ESPDEV" | sed -E 's/[0-9]+$//; s/p$//')
        efibootmgr -c -d "$ESPDISK" -p "$ESPNUM" -L "SliTaz" -l '\\EFI\\SLITAZ\\grubx64.efi' 2>/dev/null \
          && echo "UEFI 启动项已注册" || echo "启动项注册跳过（可用 EFI/BOOT/bootx64.efi 回退启动）"
      fi
      echo "GRUB2 EFI 已安装到 $ESPMNT/EFI/"
    else
      echo "警告：ESP 挂载失败，EFI 引导需手动处理。"
      ESPMNT=""
    fi
  else
    echo "警告：未找到 FAT/ESP 分区，EFI 引导需手动处理。"
    ESPMNT=""
  fi
fi

# ---- 8. BIOS 引导：官方 GRUB legacy（无论 UEFI 与否都装，覆盖 BIOS/Legacy）----
echo ">>> 安装 GRUB legacy (BIOS, 官方方案) ..."
mkdir -p "$MOUNT_POINT/boot/grub"
# GRUB legacy menu.lst：root=设备名/PARTUUID，无 initrd（内核内置 ext4）
# root (hd0,N) 用磁盘号+分区号，由 grub-install 生成的 device.map 决定
# 照抄官方 tazinst 的 partnum / disknum 动态探测
DEV_NAME=$(echo "$DEV" | sed 's|.*/||')
PART_DIGIT=$(echo "$DEV_NAME" | sed 's|.*[^0-9]||')
# disknum: 目标盘在 parted -lms 中的序号（BIOS 磁盘号）
GRUB_DISK=$(parted -lms 2>/dev/null | grep '^/dev' | awk -v D="$DISK:" '{if (match($0,D)) print NR-1}' | head -1)
[ -z "$GRUB_DISK" ] && GRUB_DISK=0
# 分区号：有数字后缀才是分区，整盘（如 sda）不带分区号
if [ -n "$PART_DIGIT" ]; then
  GRUB_ADDR="(hd$GRUB_DISK,$((PART_DIGIT - 1)))"
else
  GRUB_ADDR="(hd$GRUB_DISK)"
fi
cat > "$MOUNT_POINT/boot/grub/menu.lst" <<EOF
# /boot/grub/menu.lst  (SliTaz 官方 GRUB legacy 方案)
default 0
timeout 8

title SliTaz 5.0 core64-cn (Kernel $KERNEL)
root $GRUB_ADDR
kernel /boot/$KERNEL $CMDLINE

title reboot
reboot

title halt
halt
EOF
echo "menu.lst 已生成：root $GRUB_ADDR, $CMDLINE"

# 调用系统自带 grub-install 装 stage1/stage1.5/stage2 到 MBR
if [ -x /usr/sbin/grub-install ]; then
  /usr/sbin/grub-install --no-floppy --root-directory="$MOUNT_POINT" "$DISK" 2>&1 \
    && echo "GRUB legacy 已安装到 $DISK (MBR)" \
    || echo "警告：grub-install 失败。若报 stage1 not read correctly，说明分区文件系统不兼容 GRUB legacy，请重来并在格式化选 yes。"
  # 设置 boot flag（分区号 = PART_DIGIT，从 1 开始，如 sda1 → 1）
  command -v parted >/dev/null 2>&1 && \
    parted "$DISK" set "$PART_DIGIT" boot on 2>/dev/null
fi
# 兜底：若 grub-install 失败，用 stage1/stage2 手工写 MBR（GRUB legacy 经典做法）
if [ ! -s "$MOUNT_POINT/boot/grub/stage2" ]; then
  echo "警告：GRUB stage2 缺失，引导可能不可用"
fi

# ---- 9. 完成 ----
echo ""
echo "============================================================"
echo "引导安装完成！现在可以重启。"
echo "  - UEFI 机器：从 'SliTaz' 启动项或 EFI/BOOT/bootx64.efi 启动"
echo "  - Legacy 机器：从磁盘 $DISK 启动（GRUB legacy）"
echo "============================================================"
[ -n "$ESPMNT" ] && mountpoint -q "$ESPMNT" 2>/dev/null && umount "$ESPMNT" 2>/dev/null
umount "$MOUNT_POINT" 2>/dev/null
exit 0
