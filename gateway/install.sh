#!/usr/bin/env bash
# emby-gateway Rust 版一键替换（失败自动回滚旧版）
# 用法：root 执行  curl -fsSL <install.sh 地址> | bash
set -u

BIN_URL="https://raw.githubusercontent.com/anransu983-sketch/lin-ios-releases/main/gateway/emby-gateway-rs-0.2.1"
BIN_SHA="3b62d414bca1fe4b8ed4b9ec423387a316f1f8302cdb329d81fc7e22839aef64"
TARGET="/usr/local/bin/emby-gateway"
BACKUP="/usr/local/bin/emby-gateway.rs-0.2.0.bak"
CONFIG="/etc/emby-gateway/config.json"
TMP="$(mktemp /tmp/emby-gateway-rs.XXXXXX)"

fail() { echo "✗ $1" >&2; rm -f "$TMP"; exit 1; }

[ "$(id -u)" = "0" ] || fail "请用 root 执行"
[ -f "$CONFIG" ] || fail "找不到 $CONFIG，先确认这台装的是 emby-gateway"
[ -f "$TARGET" ] || fail "找不到 $TARGET"

echo "→ 下载 Rust 版网关…"
curl -fsSL --retry 3 -o "$TMP" "$BIN_URL" || fail "下载失败，未做任何改动"

echo "→ 校验 SHA-256…"
echo "$BIN_SHA  $TMP" | sha256sum -c - >/dev/null 2>&1 || fail "校验不通过，未做任何改动"

echo "→ 备份旧版到 $BACKUP"
cp -a "$TARGET" "$BACKUP" || fail "备份失败，未做任何改动"

rollback() {
  echo "→ 回滚旧版…" >&2
  install -m 0755 "$BACKUP" "$TARGET" && systemctl restart emby-gateway
  sleep 2
  if [ "$(systemctl is-active emby-gateway 2>/dev/null)" = "active" ]; then
    echo "✓ 已回滚，旧版运行正常" >&2
  else
    echo "✗ 回滚后服务仍异常，请看 journalctl -u emby-gateway -n 50" >&2
  fi
  rm -f "$TMP"; exit 1
}

echo "→ 替换并重启…"
install -m 0755 "$TMP" "$TARGET" || rollback
systemctl restart emby-gateway || rollback
sleep 3

[ "$(systemctl is-active emby-gateway 2>/dev/null)" = "active" ] || { echo "✗ 服务没起来" >&2; journalctl -u emby-gateway -n 20 --no-pager >&2; rollback; }

# 本机 stats 接口验证：令牌从 config 读，不回显；端口从 listen 读
TOKEN="$(python3 -c "import json;print(json.load(open('$CONFIG')).get('admin_token',''))" 2>/dev/null)"
PORT="$(python3 -c "
import json
listen=str(json.load(open('$CONFIG')).get('listen',':80'))
print(listen.rsplit(':',1)[-1] or '80')
" 2>/dev/null)"
[ -n "$PORT" ] || PORT=80

if [ -n "$TOKEN" ]; then
  CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -H "Authorization: Bearer $TOKEN" "http://127.0.0.1:$PORT/__admin/api/stats" || echo 000)"
  unset TOKEN
  if [ "$CODE" != "200" ]; then
    echo "✗ stats 接口返回 $CODE" >&2
    journalctl -u emby-gateway -n 20 --no-pager >&2
    rollback
  fi
  echo "✓ stats 接口正常"
else
  echo "⚠ config 里没读到 admin_token，跳过接口验证（服务本身在运行）"
fi

rm -f "$TMP"
echo "✓ 换好了：Rust 版网关 rs-0.2.1 运行中（回环对端免 cn_only）。打开琳反代后台确认这台版本变 rs-0.2.1、请求不再全 403。"
echo "  回滚命令：install -m 0755 $BACKUP $TARGET && systemctl restart emby-gateway"
