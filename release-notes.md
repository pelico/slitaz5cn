# SliTaz 5 core64-cn 修复版 ISO

基于官方构建链，注入硬盘安装引导修复脚本 + Docker 升级后重新构建。

## 修复内容
- `harddiskinstall.sh`：BIOS 改用系统自带 GRUB legacy（离线、不联网拉包）；
  拒绝整盘安装只接受分区；格式化禁用 ext4 的 64bit/metadata_csum
  （GRUB legacy 不兼容，避免 `stage1 not read correctly`）；root=设备名、
  无 initrd；保留 /dev 静态设备节点；UEFI 走内置 GRUB2 EFI。

## Docker 升级
- 原 `slitaz-docker` 包内置 Docker **17.03-ce**（go1.7.5, 2017-03），升级到官方
  **20.10.24** 静态二进制（docker/dockerd/containerd/runc 等全套替换）。
- 存储驱动固定为 **vfs**：内核 3.16.55 无 overlayfs，且 Docker 20.10 已移除 aufs。
- 修复了原 `daemon.json` 的 JSON 语法错误（保留阿里云 registry mirror）。

## CA 证书补全
- 原系统完全没有 CA 证书（无 `/etc/ssl` 目录），HTTPS 拉镜像、git clone 全部失败。
- 注入来自 Ubuntu 22.04 的完整证书集：`/etc/ssl/certs/ca-certificates.crt` bundle +
  hash 符号链接 + `/usr/share/ca-certificates/mozilla/` 源证书。

## 安装步骤
1. 用 GParted 对目标盘建 msdos/MBR 分区表，分一个 ext3/ext4 分区（如 sda1）。
   ext3 最稳；若用 ext4 请确保无 64bit/metadata_csum 特性。
2. live 启动本 ISO，运行“安装到硬盘”，输入分区名 `sda1`（不要输整盘 `sda`）。
3. 格式化选 yes，等待 GRUB 安装完成、提示“现在可以重启”。
4. 重启，从该磁盘启动（GRUB legacy）。

## 校验
- ISO: `slitaz5.0-core64-cn-docker-fixed.iso`
- 系统内验证：`docker version` 应显示 20.10.24；`docker info` 存储驱动为 vfs；
  `curl -I https://registry-1.docker.io/v2/` 返回 401 即 TLS 握手成功（证书生效）。
