#!/bin/sh
# Docker 17.03-ce -> 20.10.24 升级注入脚本（在容器内对 /tmp/rootfs 执行）
# 背景：
#   - 原 slitaz-docker 包是 teasiu 定制的 Docker 17.03-ce（go1.7.5, 2017-03）
#   - 内核 3.16.55 无 overlayfs 模块，且 Docker 20.10 已移除 aufs 驱动
#     -> 存储驱动必须用 vfs（功能完整，性能稍差）
#   - 官方 static 包全部静态链接，无 glibc 依赖，可在老系统直接运行
set -e
SRC=/docker20bin
DST=/tmp/rootfs/usr/bin

# 替换二进制（SliTaz 文件名 -> 官方 static 包文件名）
cp -f "$SRC/docker"                 "$DST/docker"
cp -f "$SRC/dockerd"                "$DST/dockerd"
cp -f "$SRC/docker-proxy"           "$DST/docker-proxy"
cp -f "$SRC/docker-init"            "$DST/docker-init"
cp -f "$SRC/containerd"             "$DST/docker-containerd"
cp -f "$SRC/containerd-shim-runc-v2" "$DST/docker-containerd-shim"
cp -f "$SRC/runc"                   "$DST/docker-runc"
cp -f "$SRC/ctr"                    "$DST/docker-containerd-ctr"
chmod 755 "$DST/docker" "$DST/dockerd" "$DST/docker-proxy" "$DST/docker-init" \
          "$DST/docker-containerd" "$DST/docker-containerd-shim" \
          "$DST/docker-runc" "$DST/docker-containerd-ctr"

# 重写 daemon.json：修复原文件 "]};" 的 JSON 语法错误，并固定 vfs 存储驱动
mkdir -p /tmp/rootfs/etc/docker
cat > /tmp/rootfs/etc/docker/daemon.json <<'EOF'
{
  "storage-driver": "vfs",
  "registry-mirrors": ["https://d8b3zdiw.mirror.aliyuncs.com"]
}
EOF

# /etc/init.d/dockerd 无需改动：仍引用 dockerd + daemon.json + cgroupfs-mount
echo "=== Docker upgrade injected ==="
"$SRC/docker" --version
"$SRC/dockerd" --version || true
