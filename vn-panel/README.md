# VN Panel

Panel quản lý máy chủ game giao diện tiếng Việt, thương hiệu riêng, backend Node.js tích hợp Pterodactyl Wings API.

## Chức năng hiện có
- Đăng nhập Admin bằng mật khẩu băm bcrypt.
- Dashboard và danh sách server được khai báo trong cấu hình.
- Đọc trạng thái/tài nguyên qua Wings API.
- Start / Stop / Restart và gửi lệnh console.
- Cài đặt thành systemd service trên Ubuntu/Debian.
- Menu Cloudflare Tunnel, cập nhật và gỡ cài đặt.

Đây là bản khởi đầu, không phải bản sao đầy đủ Pterodactyl. Quản lý file, database, backup, phân quyền nhiều người dùng và console stream chưa được triển khai.

## Cài đặt
Giải nén source trên VPS Ubuntu/Debian rồi chạy:

```bash
chmod +x install.sh
sudo bash install.sh
```

Menu:
1. Install Panel: chọn port 8080 hoặc 9090, nhập tài khoản và mật khẩu Admin.
2. Cloudflare Tunnel: dán tunnel token. Sau đó vào Cloudflare Zero Trust > Networks > Tunnels > Public Hostname, tạo hostname và trỏ loại HTTP về `http://localhost:8080` hoặc `http://localhost:9090`.
3. Uninstall: yêu cầu nhập `DELETE-VN-PANEL` trước khi xóa `/opt/vn-panel`, cấu hình riêng và các service do installer tạo.
4. Update: chạy `install.sh` từ thư mục source phiên bản mới đã giải nén; giữ lại `.env`.
0. Exit.

Cloudflare Tunnel token chỉ xác thực tunnel, không tự tạo hostname hoặc DNS route. Menu gỡ cài đặt không xóa cloudflared, Node.js hay tunnel trên tài khoản Cloudflare để tránh ảnh hưởng dịch vụ khác.

## Cấu hình Wings
Sau khi cài, sửa `/opt/vn-panel/.env`:

```env
WINGS_URL=https://node.example.com
WINGS_TOKEN=TOKEN_WINGS_CUA_BAN
SERVERS_JSON=[{"uuid":"SERVER_UUID","name":"Minecraft Survival","description":"Paper server","allocation":"example.com:25565"}]
```

`WINGS_URL` là địa chỉ Wings có HTTPS, không thêm `/api`. `WINGS_TOKEN` phải được giữ bí mật. UUID phải khớp server UUID mà Wings quản lý. Sau khi sửa:

```bash
sudo chmod 600 /opt/vn-panel/.env
sudo systemctl restart vn-panel
sudo systemctl status vn-panel --no-pager
```

## Đẩy source lên GitHub từ Codespaces
Tạo repository trống tên `vn-panel`, sau đó chạy trong terminal Codespaces:

```bash
git init
git add .
git commit -m "Initial VN Panel source"
git branch -M main
git remote add origin https://github.com/USERNAME/vn-panel.git
git push -u origin main
```

Thay `USERNAME` bằng username GitHub. Nếu đã có remote `origin`, dùng `git remote set-url origin https://github.com/USERNAME/vn-panel.git` thay vì `git remote add`. Không commit file `.env`, token Wings hoặc token Cloudflare.
