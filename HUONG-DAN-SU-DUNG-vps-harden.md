# Hướng dẫn sử dụng — `vps-harden.sh`

Tự động hóa 10 giai đoạn bảo mật máy chủ VPS theo bộ quy chuẩn nội bộ. Kết thúc xuất báo cáo Markdown, báo cáo HTML và thư mục chứa tệp bí mật.

## Trước khi chạy

1. **Mở sẵn console dự phòng** (noVNC/Serial) của nhà cung cấp — là đường cứu máy nếu sai.
2. **Giữ ít nhất 2 phiên SSH** đang mở, nhất là khi chạy `--ssh` và `--firewall`.
3. **Chuẩn bị khóa công khai** nếu chạy `--ssh`:
   ```bash
   export PUB_KEY="ssh-ed25519 AAAA... ten-nhan-vien"
   ```
4. Đảm bảo file mở bằng **UTF-8** (tiếng Việt có dấu) và chạy bằng `bash` (không phải `sh`).

## Cách chạy nhanh

| Nhu cầu | Lệnh |
| :--- | :--- |
| Chạy toàn bộ 10 giai đoạn | `sudo bash vps-harden.sh --all` |
| Chạy theo cấp độ | `sudo bash vps-harden.sh --level L1` |
| Chạy cấp độ tiêu chuẩn | `sudo bash vps-harden.sh --level L2` |
| Chạy cấp độ sản xuất | `sudo bash vps-harden.sh --level L3` |
| Chạy một vài giai đoạn | `sudo bash vps-harden.sh --base --ssh --firewall` |
| Chỉ nghiệm thu | `sudo bash vps-harden.sh --verify` |
| Xem trợ giúp | `bash vps-harden.sh --help` |

## Các giai đoạn

| Cờ | Giai đoạn |
| :--- | :--- |
| `--precheck` | 0 — Chuẩn bị và kiểm tra an toàn |
| `--base` | 1 — Thiết lập hệ thống nền tảng |
| `--ssh` | 2 — Quản lý tài khoản và siết chặt SSH |
| `--firewall` | 3 — Tường lửa UFW |
| `--protection` | 4 — Phòng vệ và cập nhật tự động |
| `--tailscale` | 5 — Mạng riêng cho truy cập từ xa |
| `--devtools` | 6 — Công cụ làm việc và phát triển |
| `--tunnel` | 7 — Cloudflare Tunnel |
| `--backup` | 8 — Sao lưu và phục hồi dữ liệu |
| `--audit` | 9 — Giám sát và kiểm toán |
| `--verify` | Nghiệm thu (A1–A16) |

## Biến cấu hình

Đặt trước khi chạy bằng `export TÊN_BIẾN="giá trị"`, hoặc sửa trực tiếp trong tệp script.

| Biến | Ý nghĩa | Mặc định |
| :--- | :--- | :--- |
| `HOSTNAME` | Tên máy chủ | `vps-prod-01` |
| `TZ` | Múi giờ | `Asia/Ho_Chi_Minh` |
| `ADMIN_USER` | Tài khoản quản trị | `admin_ops` |
| `PUB_KEY` | Khóa công khai (bắt buộc cho `--ssh`) | *(trống)* |
| `LAN_SUBNET` | Dải mạng nội bộ công ty | `192.168.1.0/24` |
| `DEV_PORTS` | Các cổng cho phép (bỏ trống = cả dải) | *(trống)* |
| `WITH_TAILSCALE` | Bật giao diện Tailscale trong UFW | `no` |
| `TS_AUTHKEY` | Khóa Tailscale (tùy chọn) | *(trống)* |
| `CF_TUNNEL_TOKEN` | Token Cloudflare Tunnel | *(trống)* |
| `CF_HOSTNAME` | Tên miền công khai | *(trống)* |
| `ORIGIN_PORT` | Cổng ứng dụng nội bộ | `4000` |
| `BACKUP_REPO` | Kho lưu trữ restic | *(trống)* |
| `RESTIC_PASSWORD` | Mật khẩu kho restic | *(trống)* |
| `BACKUP_PATHS` | Phạm vi sao lưu | `/var/www /etc` |
| `DISK_ALERT_THRESHOLD` | Ngưỡng cảnh báo ổ đĩa (%) | `80` |
| `OUT_DIR` | Nơi xuất kết quả | `/root/vps-hardening-ket-qua` |

## Kết quả xuất ra

Thư mục `OUT_DIR` chứa:

- `bao-cao-vps-hardening.md` — báo cáo Markdown
- `bao-cao-vps-hardening.html` — báo cáo HTML
- `secret-files/` — tệp bí mật (quyền `700`) kèm `README-QUAN-TRONG.md`

## Lưu ý an toàn

- Giai đoạn `--ssh` dừng ngay nếu thiếu `PUB_KEY` — đây là hàng rào chống mất máy chủ.
- Sau khi chạy `--ssh`, mở phiên mới đăng nhập bằng khóa để xác nhận trước khi đóng phiên cũ.
- Giai đoạn `--backup` bỏ qua phần sao lưu nếu thiếu `BACKUP_REPO` hoặc `RESTIC_PASSWORD`.
- Không đưa thư mục `secret-files/` lên kho mã nguồn công khai.
