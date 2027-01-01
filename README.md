# 31402 端口自定义数量一键脚本（inlimit）

只在服务器一侧限制即可，客户端不用改。限制某个 TCP 端口同时已建立的外部连接数，超限新连接回 RST（不黑洞，被拒的去连别人），低于上限自动放行。回环探针白名单，不误伤本机端口检查。

## 一键运行（直接运行，菜单版）

在服务器上以 root 运行，整段复制一条命令：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/xiaohu911/inlimit/main/inlimit.sh)
```

弹出菜单：`1` 安装 / 覆盖设置（手动输入端口和上限）／`2` 查看状态／`3` 卸载恢复／`0` 退出。

> 备注：教程里的 `31402` 只是默认示例。菜单选 `1` 时直接回车，默认限制 31402 端口、上限 8；想限别的端口，就手动输入那个端口和上限，限制的就是你输入的端口，不是固定只能限 31402。

没有单独的改上限选项：要改端口或上限，直接重跑原脚本选 `1`，手动输入新的端口和上限，确定后直接覆盖旧设置。只限一个端口，例如先限 100 端口、再重跑选 200 端口，最终只限 200，100 的限制会被覆盖掉。

## 一键安装（不进菜单）

安装：端口 31402，上限 8（按需改数字）。整段复制下面一条命令运行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/xiaohu911/inlimit/main/inlimit.sh) install 31402 8
```

## 改端口或上限

没有改上限命令。重跑一键运行命令，选 `1`，手动输入新端口和新上限（上限填 64 以内的数，例如 8、12、16），直接覆盖旧设置：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/xiaohu911/inlimit/main/inlimit.sh)
```

## 查看状态

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/xiaohu911/inlimit/main/inlimit.sh) status
```

显示配置、守卫服务状态、当前外部已建立连接数／上限、nft 规则表。

## 卸载恢复

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/xiaohu911/inlimit/main/inlimit.sh) uninstall
```

删守卫服务、nft 表、配置文件，恢复原样。

## 本地运行

把 `inlimit.sh` 上传到服务器任意目录后（第一条是菜单版）：

```bash
sudo bash inlimit.sh
sudo bash inlimit.sh install 31402 8
sudo bash inlimit.sh status
sudo bash inlimit.sh uninstall
```

## 原理与注意

- 守卫每 2 秒数目标端口已建立连接（ESTAB），满上限用 nftables 拒绝新连接，低于上限自动放行。
- 存量连接不清零：上限调低后等自然断开收敛；要立即生效需重启被限服务清存量。
- 修改完成后，本地电脑重启 frp 以及其它端口转发工具生效。
- 依赖：`nftables`、`python3`、`systemd`。缺 nftables 时脚本会提示安装命令。
- 仅供交流学习使用，请遵守当地法律法规，使用后果自行承担。
- 交流群：https://t.me/pinode0

## 验证

2026-12-31 试验田实测（限流原理）：端口 39998 上限 3，前 3 条连上、后 3 条立即被拒、回环仍可连；卸载恢复后服务／nft 表／配置全删干净。菜单已去掉改上限选项，改端口或上限重跑选 1 手动输入覆盖。
