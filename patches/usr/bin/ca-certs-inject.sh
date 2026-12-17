#!/bin/sh
# CA 证书注入脚本（在容器内对 /tmp/rootfs 执行）
# 背景：SliTaz rootfs 完全没有 CA 证书（无 /etc/ssl 目录、无 ca-certificates 包），
#       dockerd pull 镜像 / git clone https / curl https 全部报 x509 错误。
# 来源：GitHub runner（Ubuntu 22.04）的 /etc/ssl/certs 完整证书集，由 workflow 收集到 /ca_tmp。
#       hash 符号链接是绝对路径 /usr/share/ca-certificates/mozilla/xxx.crt，
#       我们把 mozilla 源证书放到 rootfs 的相同绝对路径下，链接在目标系统解析正确。
set -e
# bundle（Go 程序 dockerd/git/curl 默认读取 /etc/ssl/certs/ca-certificates.crt）
# + hash 符号链接（openssl CLI 与老程序用）
mkdir -p /tmp/rootfs/etc/ssl/certs
cp -a /ca_tmp/certs/. /tmp/rootfs/etc/ssl/certs/
# mozilla 源证书（使符号链接在目标系统上可解析，也供 tazpkg 体系后续使用）
mkdir -p /tmp/rootfs/usr/share/ca-certificates/mozilla
cp -a /ca_tmp/mozilla/. /tmp/rootfs/usr/share/ca-certificates/mozilla/
echo "=== CA certs injected ==="
ls /tmp/rootfs/etc/ssl/certs | wc -l
wc -l /tmp/rootfs/etc/ssl/certs/ca-certificates.crt
