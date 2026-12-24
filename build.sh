#!/usr/bin/env bash
# mihomo-trim-asuswrt —— 华硕路由器 armv8 (aarch64) / armv7 (arm32) 专用精简内核
#
# 产物：out/mihomo-trim-asuswrt-arm64（默认）
#       out/mihomo-trim-asuswrt-armv7（TARGET_ARCH=armv7）
#   仅保留客户端出站协议 · 无 TUN · GOGC=20 已烘焙
#
# 用法：
#   ./build.sh                                  # 克隆上游 + 打补丁 + 编译
#   LOW_MEMORY=1 ./build.sh                     # 缓冲减半，省内存（高吞吐 CPU 略增）
#   TARGET_ARCH=armv7 ./build.sh                # 32 位 arm（GOARM=7），默认 arm64
#   UPSTREAM_REF=v1.19.34 ./build.sh            # 指定上游 tag/branch（默认 Meta）
#   PROXY=http://127.0.0.1:7890 ./build.sh      # 克隆/依赖走代理
#   MIHOMO_DIR=/path/to/mihomo ./build.sh       # 复用已有上游源码
#   SKIP_PATCH=1 ./build.sh                     # 源码已打过补丁，跳过打补丁
#   GOCACHE=/path GOMODCACHE=/path ./build.sh   # 缓存目录不可写时指定
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIHOMO_DIR="${MIHOMO_DIR:-$ROOT/mihomo}"
OUT_DIR="${OUT_DIR:-$ROOT/out}"
REPO="${REPO:-https://github.com/MetaCubeX/mihomo}"
BRANCH="${BRANCH:-Meta}"
UPSTREAM_REF="${UPSTREAM_REF:-$BRANCH}"
PROXY="${PROXY-}"
GOPROXY_V="${GOPROXY_V:-https://goproxy.cn,direct}"
GO_BIN="${GO:-go}"
LOW_MEMORY="${LOW_MEMORY:-0}"
TAGS="no_naive no_tailscale no_zerotier no_easytier"
# 可选：LOW_MEMORY=1 时追加 with_low_memory（缓冲减半，省内存但高吞吐 CPU 略增）
if [ "$LOW_MEMORY" = "1" ]; then
  TAGS="$TAGS with_low_memory"
fi
PATCH_CLIENTONLY="$ROOT/patches/clientonly.patch"
PATCH_GC="$ROOT/patches/router-gc.patch"
TRIM_LIST="$ROOT/patches/trim-list.txt"

die() { echo "!! $*" >&2; exit 1; }

# ---------- 目标架构 ----------
# arm64 / aarch64 -> GOARCH=arm64；armv7 / arm32 -> GOARCH=arm, GOARM=7
TARGET_ARCH="${TARGET_ARCH:-arm64}"
GOARM_V=""
case "$TARGET_ARCH" in
  arm64|aarch64)
    GOARCH_V="arm64"
    ARCH_SUFFIX="arm64"
    ARCH_LABEL="aarch64 (arm64)"
    ;;
  arm|armv7|arm32)
    GOARCH_V="arm"
    GOARM_V="${GOARM:-7}"
    case "$GOARM_V" in
      5|6|7) ;;
      *) die "GOARM 只能是 5/6/7，当前为：$GOARM_V" ;;
    esac
    ARCH_SUFFIX="armv$GOARM_V"
    ARCH_LABEL="armv$GOARM_V (arm32, GOARM=$GOARM_V)"
    ;;
  *)
    die "不支持的 TARGET_ARCH：$TARGET_ARCH（可选 arm64 / armv7）"
    ;;
esac
OUT_NAME="${OUT_NAME:-mihomo-trim-asuswrt-$ARCH_SUFFIX}"

command -v "$GO_BIN" >/dev/null 2>&1 || die "找不到 go，请设置 GO=<go 路径>"
command -v git      >/dev/null 2>&1 || die "找不到 git"

echo "go  : $($GO_BIN version)"
echo "目标: linux/$GOARCH_V ($ARCH_LABEL)"
echo "裁剪: $(basename "$TRIM_LIST")"
echo "补丁: $(basename "$PATCH_CLIENTONLY") + $(basename "$PATCH_GC")"
echo "tags: $TAGS"

# ---------- 1. 取上游源码 ----------
if [ ! -e "$MIHOMO_DIR/.git" ]; then
  echo "==> 克隆 $REPO ($UPSTREAM_REF)"
  if [ -n "$PROXY" ]; then
    git -c "http.proxy=$PROXY" clone --depth 1 -b "$UPSTREAM_REF" "$REPO" "$MIHOMO_DIR" ||
    git clone --depth 1 -b "$UPSTREAM_REF" "$REPO" "$MIHOMO_DIR"
  else
    git clone --depth 1 -b "$UPSTREAM_REF" "$REPO" "$MIHOMO_DIR"
  fi
else
  echo "==> 复用已有源码 $MIHOMO_DIR（不切换上游引用）"
fi

cd "$MIHOMO_DIR"
UPSTREAM_SHA="$(git rev-parse --short HEAD)"
# 版本串优先取显式传入的 UPSTREAM_TAG；用 tag 克隆时直接从 UPSTREAM_REF 取，
# 浅克隆没有完整 tag 历史，git describe 不可靠。
if [ -n "${UPSTREAM_TAG:-}" ]; then
  :
elif [ "${UPSTREAM_REF#v}" != "$UPSTREAM_REF" ]; then
  UPSTREAM_TAG="$UPSTREAM_REF"
else
  # 只认 v* 版本 tag，避免同提交上的 Prerelease-Alpha 等滚动 tag 被误选。
  UPSTREAM_TAG="$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || echo v0.0.0)"
fi
echo "==> 上游 $UPSTREAM_TAG ($UPSTREAM_SHA)"

# ---------- 2. 裁剪 + 打补丁 ----------
# 删除的文件/目录按清单处理，不走 diff：上游改动被删文件的内容不会让补丁冲突。
trim_sources() {
  [ -f "$TRIM_LIST" ] || die "裁剪清单不存在：$TRIM_LIST"
  local rel n=0 gone=0
  while IFS= read -r rel || [ -n "$rel" ]; do
    rel="${rel%$'\r'}"
    case "$rel" in ''|'#'*) continue ;; esac
    case "$rel" in
      /*|..|../*|*/../*|*/..) die "裁剪清单里有非法路径：$rel" ;;
    esac
    if [ -d "$rel" ]; then
      rm -rf -- "$rel"
      n=$((n + 1))
    elif [ -e "$rel" ]; then
      rm -f -- "$rel"
      n=$((n + 1))
    else
      gone=$((gone + 1))
    fi
  done <"$TRIM_LIST"
  echo "==> 按 $(basename "$TRIM_LIST") 删除 $n 项（清单里 $gone 项在上游已不存在）"
}

apply_patch() { # apply_patch <补丁> <说明>
  local p="$1" what="$2"
  [ -f "$p" ] || die "补丁不存在：$p"
  if git apply --check "$p" 2>/dev/null; then
    echo "==> 应用补丁：$(basename "$p")（${what}）"
    git apply "$p"
  elif git apply --reverse --check "$p" 2>/dev/null; then
    echo "==> 补丁已应用，跳过：$(basename "$p")（${what}）"
  else
    echo "!! ${what}补丁套不上（上游可能已变动），尝试 3way"
    if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
      echo "   注意：浅克隆缺少补丁基线 blob，3way 会退化为直接应用"
    fi
    git apply --3way "$p" || die "${what}补丁冲突，请按 README「上游更新」重新生成补丁"
  fi
}

if [ "${SKIP_PATCH:-0}" != "1" ]; then
  trim_sources
  apply_patch "$PATCH_CLIENTONLY" "裁剪"
  apply_patch "$PATCH_GC" "GC 调优"
  # go.mod / go.sum 不放进补丁：上游每次调整依赖都会让静态 hunk 冲突。
  # 源码裁剪完后再跑 tidy，按当前真正保留的包重新生成依赖列表。
  echo "==> 用 go mod tidy 更新 go.mod / go.sum"
  GOPROXY="$GOPROXY_V" GOSUMDB=off "$GO_BIN" mod tidy ||
    die "go mod tidy 失败，请检查 GOPROXY（当前 $GOPROXY_V）或网络"
fi

# ---------- 3. 用 stub 替换 sing_tun（摘掉 TUN 及其依赖） ----------
STUB_DIR="listener/sing_tun"
BACKUP_DIR="$(mktemp -d)"
cp -a "$STUB_DIR"/. "$BACKUP_DIR"/
restore_stub() {
  rm -f "$STUB_DIR"/*.go
  cp -a "$BACKUP_DIR"/. "$STUB_DIR"/
  rm -rf "$BACKUP_DIR"
}
trap restore_stub EXIT

rm -f "$STUB_DIR"/*.go
cat > "$STUB_DIR/stub_notun.go" <<'STUB'
package sing_tun

import (
	"errors"

	"github.com/metacubex/mihomo/adapter/inbound" // 注意：不是 listener/inbound（会 import cycle）
	C "github.com/metacubex/mihomo/constant"
	LC "github.com/metacubex/mihomo/listener/config"
)

type Listener struct{}

func New(options LC.Tun, tunnel C.Tunnel, additions ...inbound.Addition) (l *Listener, err error) {
	return nil, errors.New("TUN support is disabled in this build")
}

func (l *Listener) OnReload()       {}
func (l *Listener) Close() error    { return nil }
func (l *Listener) Config() LC.Tun  { return LC.Tun{} }
func (l *Listener) Address() string { return "" }
STUB

# ---------- 4. 编译 ----------
mkdir -p "$OUT_DIR"
VARIANT_SUFFIX=""
if [ "$LOW_MEMORY" = "1" ]; then
  VARIANT_SUFFIX="-lowmem"
fi
VER="${VERSION:-${UPSTREAM_TAG}-trim-asuswrt${VARIANT_SUFFIX}-${UPSTREAM_SHA}}"
export GOPROXY="$GOPROXY_V" GOSUMDB=off CGO_ENABLED=0 GOOS=linux GOARCH="$GOARCH_V"
if [ -n "$GOARM_V" ]; then
  export GOARM="$GOARM_V"
fi

echo "==> 编译 $OUT_NAME（$VER）"
"$GO_BIN" build -tags "$TAGS" -trimpath \
  -ldflags "-s -w -buildid= -X github.com/metacubex/mihomo/constant.Version=$VER" \
  -o "$OUT_DIR/$OUT_NAME" .

# ---------- 5. 自检 ----------
# 这些包一旦被链接回来，说明裁剪漏了（上游新增文件、或补丁没跟上）
for dep in metacubex/sing-tun metacubex/gvisor metacubex/mipstack metacubex/naiveproxy-go; do
  if strings "$OUT_DIR/$OUT_NAME" | grep -q -- "$dep"; then
    die "裁剪没生效：$dep 仍被链接（往 patches/trim-list.txt 补漏删的文件）"
  fi
done

echo
echo "产物: $OUT_DIR/$OUT_NAME"
ls -l "$OUT_DIR/$OUT_NAME" | awk '{print "  大小: " $5 " 字节"}'
echo "  sha256: $(sha256sum "$OUT_DIR/$OUT_NAME" | cut -d' ' -f1)"
