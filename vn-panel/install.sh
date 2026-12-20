#!/usr/bin/env bash
set -Eeuo pipefail
DIR=/opt/vn-panel
SERVICE=vn-panel
CF_SERVICE=cloudflared-vn-panel
SRC="$(cd -- "$(dirname -- "$0")" && pwd)"
[[ $EUID -eq 0 ]] || { echo 'Chạy bằng sudo: sudo bash install.sh'; exit 1; }
pause(){ read -r -p 'Nhấn Enter để tiếp tục...' _ || true; }
install_node(){
  if command -v node >/dev/null && command -v npm >/dev/null && [[ "$(node -p 'Number(process.versions.node.split(".")[0])')" -ge 20 ]]; then return; fi
  apt-get update; apt-get install -y ca-certificates curl gnupg openssl
  install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg
  chmod 644 /etc/apt/keyrings/nodesource.gpg
  echo 'deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main' >/etc/apt/sources.list.d/nodesource.list
  apt-get update; apt-get install -y nodejs
}
install_panel(){
  read -r -p 'Nhập port [8080/9090] (Enter=8080): ' port; port=${port:-8080}
  [[ $port == 8080 || $port == 9090 ]] || { echo 'Chỉ nhận port 8080 hoặc 9090'; return; }
  if ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "(:|])${port}$"; then echo "Port $port đang được sử dụng"; return; fi
  read -r -p 'Tài khoản Admin [admin]: ' admin; admin=${admin:-admin}
  [[ $admin =~ ^[a-zA-Z0-9_.-]{3,32}$ ]] || { echo 'Tên tài khoản không hợp lệ'; return; }
  read -r -s -p 'Mật khẩu Admin (ít nhất 12 ký tự): ' pass; echo
  [[ ${#pass} -ge 12 ]] || { echo 'Mật khẩu quá ngắn'; unset pass; return; }
  [[ ! -e $DIR ]] || { echo "Đã tồn tại $DIR, dùng mục 4 để cập nhật"; unset pass; return; }
  install_node; mkdir -p "$DIR"; cp -a "$SRC/." "$DIR/"
  rm -rf "$DIR/.git" "$DIR/node_modules" "$DIR/client/node_modules" "$DIR/client/dist"
  cd "$DIR"; npm install --omit=dev
  hash=$(node -e "console.log(require('bcryptjs').hashSync(process.argv[1],12))" "$pass"); unset pass
  secret=$(openssl rand -hex 32)
  cat >"$DIR/.env" <<EOT
PORT=$port
JWT_SECRET=$secret
ADMIN_USER=$admin
ADMIN_PASSWORD_HASH=$hash
WINGS_URL=
WINGS_TOKEN=
SERVERS_JSON=[]
CLIENT_ORIGIN=
EOT
  chmod 600 "$DIR/.env"
  cat >/etc/systemd/system/$SERVICE.service <<EOT
[Unit]
Description=VN Panel
After=network.target
[Service]
Type=simple
WorkingDirectory=$DIR
Environment=NODE_ENV=production
EnvironmentFile=$DIR/.env
ExecStart=/usr/bin/node $DIR/server/index.js
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOT
  systemctl daemon-reload; systemctl enable --now "$SERVICE"
  echo "Cài xong: http://IP-VPS:$port | Admin: $admin"
  echo "Cấu hình Wings trong $DIR/.env rồi chạy systemctl restart $SERVICE"
}
cloudflare(){
  [[ -d $DIR ]] || { echo 'Cài panel trước'; return; }
  port=$(grep '^PORT=' "$DIR/.env" | cut -d= -f2-)
  read -r -p "Port [8080/9090] (Enter giữ $port): " choice; choice=${choice:-$port}
  [[ $choice == 8080 || $choice == 9090 ]] || { echo 'Port không hợp lệ'; return; }
  if [[ $choice != "$port" ]]; then sed -i "s/^PORT=.*/PORT=$choice/" "$DIR/.env"; systemctl restart "$SERVICE"; port=$choice; fi
  if ! command -v cloudflared >/dev/null 2>&1; then
    mkdir -p /usr/share/keyrings
    curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o /usr/share/keyrings/cloudflare-main.gpg
    echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main' >/etc/apt/sources.list.d/cloudflared.list
    apt-get update; apt-get install -y cloudflared
  fi
  echo "Trong Cloudflare Zero Trust > Networks > Tunnels > Public Hostname, đặt HTTP://localhost:$port"
  read -r -s -p 'Dán Tunnel token: ' token; echo
  [[ -n $token ]] || { echo 'Token trống'; return; }
  install -d -m 700 /etc/vn-panel
  { printf 'TUNNEL_TOKEN='; printf '%s' "$token"; printf '\n'; } >/etc/vn-panel/cloudflare-token.env
  unset token; chmod 600 /etc/vn-panel/cloudflare-token.env
  cat >/etc/systemd/system/$CF_SERVICE.service <<'EOT'
[Unit]
Description=Cloudflare Tunnel for VN Panel
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
EnvironmentFile=/etc/vn-panel/cloudflare-token.env
ExecStart=/usr/bin/cloudflared tunnel run --token ${TUNNEL_TOKEN}
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOT
  systemctl daemon-reload; systemctl enable --now "$CF_SERVICE"
  echo 'Tunnel đã chạy. Token không tự tạo hostname/DNS; hãy tạo Public Hostname trên Cloudflare.'
}
update_panel(){
  [[ -d $DIR ]] || { echo 'Chưa cài panel'; return; }
  apt-get update && apt-get install -y rsync
  [[ $SRC != "$DIR" ]] || { echo 'Giải nén source mới ở thư mục khác rồi chạy install.sh'; return; }
  systemctl stop "$SERVICE" || true
  cp "$DIR/.env" /tmp/vn-panel-env-backup
  rsync -a --delete --exclude='.env' --exclude='node_modules' --exclude='client/node_modules' --exclude='client/dist' "$SRC/" "$DIR/"
  cd "$DIR"; npm install --omit=dev
  cp /tmp/vn-panel-env-backup "$DIR/.env"; chmod 600 "$DIR/.env"; rm -f /tmp/vn-panel-env-backup
  systemctl restart "$SERVICE"; echo 'Đã cập nhật, giữ nguyên .env'
}
uninstall_panel(){
  echo "Sẽ xóa $DIR và service VN Panel/Cloudflare riêng do script tạo."
  read -r -p 'Nhập DELETE-VN-PANEL để xác nhận: ' confirm
  [[ $confirm == DELETE-VN-PANEL ]] || { echo 'Đã hủy'; return; }
  systemctl disable --now "$SERVICE" 2>/dev/null || true
  systemctl disable --now "$CF_SERVICE" 2>/dev/null || true
  rm -f "/etc/systemd/system/$SERVICE.service" "/etc/systemd/system/$CF_SERVICE.service"
  rm -rf "$DIR" /etc/vn-panel
  systemctl daemon-reload
  echo 'Đã gỡ VN Panel. Không xóa Node.js/cloudflared hay tunnel trên tài khoản Cloudflare.'
}
while true; do
  clear || true
  echo '========== VN PANEL INSTALLER =========='
  echo '1) Install Panel'
  echo '2) Cloudflare Tunnel'
  echo '3) Uninstall Panel'
  echo '4) Update Panel'
  echo '0) Exit'
  read -r -p 'Chọn: ' choice
  case "$choice" in
    1) install_panel; pause;;
    2) cloudflare; pause;;
    3) uninstall_panel; pause;;
    4) update_panel; pause;;
    0) exit 0;;
    *) echo 'Lựa chọn không hợp lệ'; pause;;
  esac
done
