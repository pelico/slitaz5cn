# SliTaz 5 core64-cn 修复版 ISO

基于官方构建链，注入硬盘安装引导修复脚本后重新构建。

## 修复内容
- `harddiskinstall.sh`：BIOS 改用系统自带 GRUB legacy（离线、不联网拉包）；
  拒绝整盘安装只接受分区；格式化禁用 ext4 的 64bit/metadata_csum
  （GRUB legacy 不兼容，避免 `stage1 not read correctly`）；root=设备名、
  无 initrd；保留 /dev 静态设备节点；UEFI 走内置 GRUB2 EFI。

## 安装步骤
1. 用 GParted 对目标盘建 msdos/MBR 分区表，分一个 ext3/ext4 分区（如 sda1）。
   ext3 最稳；若用 ext4 请确保无 64bit/metadata_csum 特性。
2. live 启动本 ISO，运行“安装到硬盘”，输入分区名 `sda1`（不要输整盘 `sda`）。
3. 格式化选 yes，等待 GRUB 安装完成、提示“现在可以重启”。
4. 重启，从该磁盘启动（GRUB legacy）。

## 校验
- ISO: `slitaz5.0-core64-cn-docker-fixed.iso`
