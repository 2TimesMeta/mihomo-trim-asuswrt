# mihomo-trim-asuswrt

华硕路由器 **armv8 (aarch64) / armv7 (32 位 arm32)** 专用的 mihomo 精简内核。只做一件事：
给路由器出一个低内存的透明代理二进制，替换 MerlinClash / Magic Catling 等插件里的
`/koolshare/bin/clash`。

- 只保留客户端出站协议（vless / vmess / trojan / ss / hysteria2 / tuic / anytls / mieru 等）
- **无 TUN**：`listener/sing_tun` 换成 stub，`sing-tun` / `gvisor` / `mipstack` 都不进二进制
- **GOGC=20 已烘焙**：环境变量 `GOGC` / `GOMEMLIMIT` 仍可覆盖
- **低内存模式可选**：`LOW_MEMORY=1 ./build.sh` 把 TCP/UDP 中继缓冲减半（32K→16K、16K→8K），省内存但高吞吐时 CPU 略增，默认关闭
- **双架构**：默认 aarch64；`TARGET_ARCH=armv7 ./build.sh` 出 32 位 armv7（GOARM=7）
- **自动发布**：GitHub Actions 跟随上游 mihomo release，发 4 个 tar.gz（两架构 × 默认/低内存）

## 要求

- Go 1.21+（开发时用的是 1.27）
- git
- 目标机：运行 Asuswrt / Merlin 固件的 armv8 (aarch64) 或 armv7 (arm32) 路由器
  （部署前用 `uname -m` 确认；`deploy.sh` 会自动识别 aarch64/armv7 并选择 `out/` 下对应二进制）

## 构建

```bash
./build.sh                                  # aarch64（默认）
TARGET_ARCH=armv7 ./build.sh                # 32 位 armv7
LOW_MEMORY=1 ./build.sh                     # aarch64 低内存版
TARGET_ARCH=armv7 LOW_MEMORY=1 ./build.sh   # armv7 低内存版
```

首次会自动浅克隆上游 mihomo（默认 `Meta` 分支，`UPSTREAM_REF` 可指定 tag），
然后按名单裁剪、打两个补丁、编译。

产物：`out/mihomo-trim-asuswrt-arm64` 或 `out/mihomo-trim-asuswrt-armv7`

可覆盖的环境变量：

| 变量 | 说明 |
|---|---|
| `MIHOMO_DIR` | 复用已有上游源码目录（默认 `./mihomo`） |
| `OUT_DIR` | 产物目录（默认 `./out`） |
| `TARGET_ARCH` | `arm64`（默认，aarch64）或 `armv7`（GOARCH=arm，GOARM=7） |
| `GOARM` | `TARGET_ARCH=armv7` 时的 ARM 版本，默认 7（可选 5/6，产物名随之变成 `armv5`/`armv6`） |
| `UPSTREAM_REF` | 上游 tag/branch，默认 `Meta`；如 `v1.19.34` |
| `UPSTREAM_TAG` | 显式指定版本串里的上游 tag（默认从 `UPSTREAM_REF` 推断） |
| `OUT_NAME` | 覆盖产物文件名 |
| `PROXY` | 克隆/依赖走的 HTTP 代理，如 `http://127.0.0.1:7890` |
| `GOPROXY_V` | Go 模块代理（默认 `https://goproxy.cn,direct`） |
| `SKIP_PATCH=1` | 源码已打过补丁时跳过 |
| `LOW_MEMORY=1` | 中继缓冲减半，省内存；高吞吐时 CPU 略增（默认关闭） |
| `VERSION` | 覆盖写入二进制的版本串 |
| `GOCACHE` / `GOMODCACHE` | 缓存目录不可写时指定 |

> `LOW_MEMORY=1` 省的是内存：每条连接的中继缓冲从 32K/16K 降到 16K/8K。代价是同样的流量下
> 读写与 syscall 次数约翻倍，CPU 会略升、流量越大越明显，所以默认不开启。

## 部署到路由器

用自带脚本，一条命令搞定（备份 → 上传 → 自检 → 替换 → 可选重启）：

```bash
./deploy.sh -H 192.168.50.1 -u your-username -i ~/.ssh/id_ed25519 -y
```

`-H` 填路由器的 LAN 地址（华硕默认 `192.168.50.1`），`-u` 填你首次启用路由器时设置的
管理员用户名，`-i` 指向你的私钥。

脚本连上后会读远端 `uname -m`，自动从 `out/` 选择对应二进制：

| 远端 `uname -m` | 默认二进制 |
|---|---|
| `aarch64` / `arm64` | `out/mihomo-trim-asuswrt-arm64` |
| `armv7l` / `armv8l` | `out/mihomo-trim-asuswrt-armv7` |
| `armv6l` | `out/mihomo-trim-asuswrt-armv6`（没有则退回 `-armv5`） |
| `armv5l` | `out/mihomo-trim-asuswrt-armv5` |

找不到对应文件会提示先构建；也可以用 `-b` 手动指定（例如 Release 包解压后的 `mihomo`）。
显式 `-b` 仍会校验二进制架构，`--force` 可跳过。armv6/armv5 上放错 `GOARM` 的二进制
会在替换前的远端 `-v` 自检阶段被拦下，不会写坏现有内核。

常用参数：

| 参数 | 说明 |
|---|---|
| `-H, --host` | 路由器地址（必填） |
| `-p, --port` | SSH 端口（默认 22） |
| `-u, --user` | SSH 用户（脚本默认 root，实际填路由器管理员用户名） |
| `-i, --key` | 私钥文件 |
| `-P, --password` | 密码（走 `SSH_ASKPASS`，**不需要 sshpass**） |
| `-d, --dry-run` | 只检查不写入 |
| `-y, --yes` | 跳过确认 |
| `-R, --restart` | 替换后执行 `/koolshare/scripts/clash_config.sh restart` |
| `-r, --remote-bin` | 远端路径（默认 `/koolshare/bin/clash`） |
| `-b, --binary` | 手动指定二进制（默认按远端架构自动选择） |
| `-f, --force` | 跳过架构兼容/空间检查（跨架构强刷时用） |

脚本做的事：

1. 连不上时自动检测系统 ssh 配置权限问题，改用 `-F /dev/null` 重试
2. 识别远端架构（aarch64 / armv7 / armv6 / armv5），自动选择并校验本地二进制，检查目标分区与 `/tmp` 剩余空间（替换前会先删旧文件，所以旧文件大小可计入可用空间）
3. 把旧内核**下载到本地** `backup/clash-<时间戳>`（大小校验）
4. 上传到 `/tmp/mihomo-trim-asuswrt.new`，在远端跑 `-v` 自检
5. 自检通过才替换；替换后再次自检，失败**自动回滚**到备份
6. 可选执行插件重启命令

> 密码建议用环境变量传，避免出现在 `ps` 里：
> `DEPLOY_PASSWORD='your-password' ./deploy.sh -H 192.168.50.1 -u your-username -y`

不想用脚本时的手工流程（路由器没有 `sftp-server`，`scp` 会失败，用管道）：

```bash
R=your-username@192.168.50.1          # 换成你的路由器地址与管理用户名
ssh $R 'cat /koolshare/bin/clash' > clash-old.bak                      # 备份
ssh $R 'cat > /tmp/clash-new && chmod +x /tmp/clash-new' < out/mihomo-trim-asuswrt-arm64  # armv7 用 -armv7
ssh $R '/tmp/clash-new -v'                                              # 自检
ssh $R 'rm -f /koolshare/bin/clash && cp /tmp/clash-new /koolshare/bin/clash \
        && chmod +x /koolshare/bin/clash && rm -f /tmp/clash-new'
```

然后在插件里**关闭再开启**。

## 配置要点

- 不需要 `tun:` 段；写了也只会打一行错误日志，不会崩。
- 想进一步压内存：精简 `rule-providers`（每个 http provider 都常驻内存）、
  或设 `GOMEMLIMIT=48MiB` 作为硬上限。

## 实测（aarch64 / 4 核 / 1 GB 内存）

配置：36 节点订阅 + 64 个 rule-providers + 101 条规则。下表本项目数据基于 `LOW_MEMORY=1` 构建。

| 形态 | 二进制 | 常驻内存 |
|---|---|---|
| 上游内核 v1.19.24（UPX + gvisor + TUN） | 7.9 MB（UPX） | 78.9 MB |
| 本项目产物（v1.19.34 构建） | 25.1 MB（未压缩） | **47–48 MB** |

> **别用 UPX**：UPX 启动时把整镜像解压到匿名内存，RSS 反而更高。未压缩的代码页是
> file-backed，可被内核回收。本项目刻意不压缩。

## 自动发布（GitHub Actions）

`.github/workflows/release.yml` 跟随 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo)
的上游 release 自动构建并发布到本仓库 Releases，每次出 **4 个 tar.gz**：

| 包 | 架构 | 构建标签 |
|---|---|---|
| `mihomo-trim-asuswrt-<tag>-linux-armv7.tar.gz` | armv7 / arm32 | 默认 |
| `mihomo-trim-asuswrt-<tag>-linux-armv7-lowmem.tar.gz` | armv7 / arm32 | `with_low_memory` |
| `mihomo-trim-asuswrt-<tag>-linux-arm64.tar.gz` | aarch64 / arm64 | 默认 |
| `mihomo-trim-asuswrt-<tag>-linux-arm64-lowmem.tar.gz` | aarch64 / arm64 | `with_low_memory` |

包内是 `mihomo`（静态链接、未压缩）和这份 README。

触发方式：

- **定时**：每 6 小时查一次上游最新稳定 release；本仓库已有同名 release 且 4 个包齐全就跳过。
- **手动**：Actions → Release trim binaries → Run workflow，可填上游 tag（留空取 latest）。
- **代码变更**：`build.sh` / `patches/**` / workflow 推到 `main` 时重建并覆盖当前最新版本的资产
  （例如补丁适配了新上游后，不必等下一个版本）。

发布使用的 tag 与上游一致（如 `v1.19.34`），二进制的 `-v` 版本串为
`v1.19.34-trim-asuswrt[-lowmem]-<上游短 SHA>`。不需要配置 secret，使用仓库自带的
`GITHUB_TOKEN`（`contents: write`）。

> workflow 依赖仓库里已提交的 `patches/trim-list.txt`、`patches/*.patch` 和 `build.sh`；
> 只放在本地不提交，CI 会构建失败。
>
> 如果仓库的 Settings → Actions → General → Workflow permissions 被设为只读，需要改成
> **Read and write**，否则发 Release 会因权限不足失败（workflow 里已声明 `contents: write`）。

## 上游更新

不想手动跟时，上面的 Actions 会定时检查并自动发布；改完补丁 push 后也会立即重建。
下面的本地流程用于改补丁/调试。

```bash
git -C mihomo fetch --depth 1 origin Meta && git -C mihomo reset --hard FETCH_HEAD
./build.sh
```

删除哪些文件写在 `patches/trim-list.txt` 里（逐行 `path` 或整目录 `path/`），
构建时按名单直接删，不参与 diff —— 所以上游改动、甚至重命名被裁掉的文件都不会造成冲突。
上游新增了要裁的协议文件时，往名单里加一行即可。

只有 `patches/clientonly.patch`（改 8 个代码文件）需要跟上上游。套不上时：

```bash
cd mihomo
git apply --reject ../patches/clientonly.patch   # 看 .rej 逐个并入
# 改完后只导出这 8 个文件的改动，别把删除和 go.mod/go.sum 算进补丁
git diff HEAD -- adapter/parser.go component/generator/cmd.go config/config.go \
  hub/executor/executor.go hub/route/configs.go \
  listener/listener.go listener/parse.go listener/sing_tun/server.go > ../patches/clientonly.patch
```

`go.mod` / `go.sum` 不用手改也不进补丁：`./build.sh` 在裁剪、打完补丁后会自动跑
`go mod tidy`，按当前保留的包重新生成依赖列表（上游改依赖版本也不会再让补丁冲突）。
`router-gc.patch` 只动 `main.go`，上游很少改这个文件，通常不用重新生成。

## 目录

```
CHANGELOG.md                # 更新日志
.github/workflows/release.yml  # 自动跟随上游，发布 4 个 tar.gz
build.sh                    # 一键构建（aarch64 / armv7，默认 + 低内存）
deploy.sh                   # 一键部署（ssh，自动识别 aarch64/armv7，支持密钥/密码）
patches/trim-list.txt       # 裁剪名单：删 28 个目录 + 74 个文件（服务端和用不上的协议）
patches/clientonly.patch    # 裁剪：改 8 个文件（协议表、inbound 等；go.mod/go.sum 由 build.sh 自动 tidy）
patches/router-gc.patch     # main.go：GOGC=20 烘焙
mihomo/                     # 上游源码（构建时克隆，已 gitignore）
out/                        # 产物（已 gitignore）
backup/                     # deploy.sh 备份的旧内核（已 gitignore）
```

## 许可

mihomo 本身以 GPL-3.0 发布；本项目的补丁与脚本同样按 GPL-3.0 使用与分发。
