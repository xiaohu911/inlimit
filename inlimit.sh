#!/usr/bin/env bash
# inlimit.sh - 通用服务器入站连接数限制（只限制服务器一侧即可）
# 原理：守卫每2秒数目标端口已建立连接(ESTAB)，满上限就用 nftables
#       拒绝新连接(回 RST，不黑洞)，低于上限自动放行。回环探针白名单。
# 用法：
#   sudo bash inlimit.sh install [端口] [上限]   # 默认 31402 / 8；改端口或上限就重跑手动输入，直接覆盖旧设置（只限一个端口）
#   sudo bash inlimit.sh status                  # 看状态
#   sudo bash inlimit.sh uninstall               # 卸载干净
set -euo pipefail
CONF=/etc/inlimit.conf
GUARD=/usr/local/bin/inlimit_guard.py
UNIT=/etc/systemd/system/inlimit-guard.service

need_root() { [ "$(id -u)" = 0 ] || { echo "请用 root 运行：sudo bash $0 $*"; exit 1; }; }
valid_num() { case "$1" in ''|*[!0-9]*) return 1;; *) return 0;; esac; }

write_guard() {
cat > "$GUARD" <<'PY'
#!/usr/bin/env python3
# In-limit guard: cap concurrent external ESTAB on configured tcp port.
# Counts real ESTAB via ss (ct count cannot be retuned in place: replace
# resets its counter and stock connections become uncounted), toggles a
# reject-new nft rule. Loopback probe whitelisted before the reject rule.
import subprocess, time, re
CONF = "/etc/inlimit.conf"
def load():
    d = {"PORT": "31402", "LIMIT": "8"}
    try:
        for line in open(CONF):
            if "=" in line:
                k, v = line.strip().split("=", 1); d[k] = v
    except FileNotFoundError:
        pass
    return int(d["PORT"]), int(d["LIMIT"])
def run(c):
    return subprocess.run(c, shell=True, capture_output=True, text=True)
def ensure(port):
    if run("nft list table inet inlimit").returncode != 0:
        run("nft add table inet inlimit")
        run("nft add chain inet inlimit input '{ type filter hook input priority filter - 10; policy accept; }'")
    out = run("nft -a list chain inet inlimit input").stdout
    if "probe-whitelist" not in out:
        run(f"nft insert rule inet inlimit input ip saddr 127.0.0.1 tcp dport {port} accept comment '\"probe-whitelist\"'")
        run(f"nft insert rule inet inlimit input ip6 saddr ::1 tcp dport {port} accept comment '\"probe-whitelist6\"'")
def guard_handle():
    out = run("nft -a list chain inet inlimit input").stdout
    for line in out.splitlines():
        if "inlimit-guard" in line:
            m = re.search(r"# handle (\d+)", line)
            if m: return m.group(1)
    return None
def estab(port):
    r = run(f"ss -tn state established sport = :{port}")
    if r.returncode != 0: return None
    n = 0
    for line in r.stdout.splitlines()[1:]:
        parts = line.split()
        if len(parts) < 4: continue
        peer = parts[3]
        if peer.startswith("127.0.0.1:") or peer.startswith("[::1]:"):
            continue
        n += 1
    return n
port, limit = load()
ensure(port)
print(f"inlimit-guard start port={port} limit={limit}", flush=True)
while True:
    try:
        p2, l2 = load()
        if (p2, l2) != (port, limit):
            run("nft delete table inet inlimit"); port, limit = p2, l2; ensure(port)
            print(f"config reload port={port} limit={limit}", flush=True)
        n = estab(port); h = guard_handle()
        if n is not None and n >= limit and h is None:
            run(f"nft add rule inet inlimit input tcp dport {port} ct state new reject with tcp reset comment '\"inlimit-guard\"'")
            print(f"estab={n} >= {limit}: reject-new ON", flush=True)
        elif n is not None and n < limit and h is not None:
            run(f"nft delete rule inet inlimit input handle {h}")
            print(f"estab={n} < {limit}: reject-new OFF", flush=True)
    except Exception as e:
        print("error", e, flush=True)
    time.sleep(2)
PY
chmod +x "$GUARD"
}

if [ $# -eq 0 ]; then
  echo "=== 入站连接数限制 ==="
  echo "1) 安装 / 覆盖设置（手动输入端口和上限；改端口或上限就重跑选这一项）"
  echo "2) 查看状态"
  echo "3) 卸载恢复（删服务、规则、配置，恢复原样）"
  echo "0) 退出"
  read -rp "选一个: " choice
  # 不 exec "$0" 重跑自己：一键 bash <(curl ...) 时 $0 是 /dev/fd/63，
  # 管道已被读过一遍，重开会从中间读起丢函数定义（need_root not found）。
  # 改为设好参数直接往下走同一份脚本。
  case "$choice" in
    1) read -rp "端口 [31402]: " p; read -rp "上限（64以内）[8]: " l; set -- install "${p:-31402}" "${l:-8}";;
    2) set -- status;;
    3) read -rp "确认卸载恢复？输入 y: " y; if [ "$y" = y ]; then set -- uninstall; else echo "已取消"; exit 0; fi;;
    *) exit 0;;
  esac
fi
cmd="${1:-status}"
case "$cmd" in
install)
  need_root "$@"
  PORT="${2:-31402}"; LIMIT="${3:-8}"
  valid_num "$PORT" && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || { echo "端口不对：$PORT"; exit 1; }
  valid_num "$LIMIT" && [ "$LIMIT" -ge 1 ] && [ "$LIMIT" -le 64 ] || { echo "上限不对：$LIMIT（填 64 以内的正整数）"; exit 1; }
  command -v nft >/dev/null || { echo "缺 nftables，先装：apt install -y nftables 或 yum install -y nftables"; exit 1; }
  command -v python3 >/dev/null || { echo "缺 python3，先装 python3"; exit 1; }
  printf 'PORT=%s\nLIMIT=%s\n' "$PORT" "$LIMIT" > "$CONF"
  write_guard
  cat > "$UNIT" <<EOF
[Unit]
Description=In-limit guard tcp/$PORT cap $LIMIT
After=network.target
[Service]
ExecStart=/usr/bin/python3 $GUARD
Restart=always
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable inlimit-guard >/dev/null
  nft delete table inet inlimit 2>/dev/null || true
  systemctl restart inlimit-guard
  sleep 3
  echo "已安装（覆盖旧设置，只限一个端口）：端口 $PORT 上限 $LIMIT（回环探针白名单，超限新连接回 RST）"
  systemctl is-active inlimit-guard
  ;;
status)
  if [ -f "$CONF" ]; then cat "$CONF"; else echo "未安装"; exit 0; fi
  PORT=$(sed -n 's/^PORT=//p' "$CONF"); LIMIT=$(sed -n 's/^LIMIT=//p' "$CONF")
  echo "服务：$(systemctl is-active inlimit-guard 2>/dev/null || echo inactive)"
  N=$(ss -tn state established "sport = :$PORT" 2>/dev/null | tail -n +2 | grep -vc '127\.0\.0\.1:\|\[::1\]:' || true)
  echo "当前外部已建立连接：$N / 上限 $LIMIT"
  nft list table inet inlimit 2>/dev/null || echo "nft 表不存在"
  ;;
uninstall)
  need_root "$@"
  systemctl disable --now inlimit-guard 2>/dev/null || true
  nft delete table inet inlimit 2>/dev/null || true
  rm -f "$UNIT" "$GUARD" "$CONF"
  systemctl daemon-reload
  echo "已卸载干净（服务、nft 表、配置全删）"
  ;;
*)
  echo "用法：sudo bash $0 install [端口] [上限] | status | uninstall（改端口或上限：重跑选1手动输入，直接覆盖）"
  exit 1
  ;;
esac
