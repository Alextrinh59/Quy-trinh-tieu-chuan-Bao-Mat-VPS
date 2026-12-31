# Hướng dẫn sử dụng — `vps-harden.sh` (bản gọn 3 giai đoạn)

Script tự động hóa **3 việc bảo mật cốt lõi** cho VPS, dùng để lồng vào quy trình tạo VPS tự động. Kết thúc xuất báo cáo Markdown, báo cáo HTML và thư mục chứa tệp bí mật.

## Trước khi chạy

1. **Mở sẵn console dự phòng** (noVNC/Serial) của nhà cung cấp — là đường cứu máy nếu sai.
2. **Giữ ít nhất 2 phiên SSH** đang mở, nhất là khi chạy giai đoạn SSH.
3. **Chuẩn bị khóa công khai** cho tài khoản quản trị:
   ```bash
   export PUB_KEY="ssh-ed25519 AAAA... ten-nhan-vien"
   ```
4. **Khai báo dải IP được phép SSH** (mặc định `192.168.1.0/24`), nhiều dải cách nhau dấu phẩy:
   ```bash
   export ALLOW_SSH_IPS="192.168.1.0/24,10.0.0.0/8"
   ```
5. Chạy bằng `bash` (không dùng `sh`), file mở bằng UTF-8.

## Cách chạy nhanh

| Nhu cầu | Lệnh |
| :--- | :--- |
| Chạy cả 3 giai đoạn | `sudo bash vps-harden.sh --all` |
| Chỉ tài khoản & SSH | `sudo bash vps-harden.sh --ssh` |
| Chỉ tường lửa UFW | `sudo bash vps-harden.sh --firewall` |
| Chỉ Fail2ban | `sudo bash vps-harden.sh --fail2ban` |
| Xem trợ giúp | `bash vps-harden.sh --help` |

## Ba giai đoạn

| Cờ | Giai đoạn | Nội dung |
| :--- | :--- | :--- |
| `--ssh` | 1 — Tài khoản & SSH | Tạo tài khoản quản trị, cài khóa công khai, SSH chỉ dùng key, khóa `root`, **chặn SSH theo IP** (`Match Address`) |
| `--firewall` | 2 — Tường lửa UFW | Mặc định từ chối incoming, cho phép outgoing, chỉ cho phép dải mạng công ty |
| `--fail2ban` | 3 — Fail2ban | Bật jail `sshd`, tối đa 5 lần sai, đồng bộ chặn vào UFW |

## Biến cấu hình

Đặt trước khi chạy bằng `export TÊN_BIẾN="giá trị"`, hoặc sửa trực tiếp trong tệp script.

| Biến | Ý nghĩa | Mặc định |
| :--- | :--- | :--- |
| `ADMIN_USER` | Tài khoản quản trị | `admin_ops` |
| `PUB_KEY` | Khóa công khai (bắt buộc cho `--ssh`) | *(trống)* |
| `ALLOW_SSH_IPS` | IP/CIDR được phép SSH, cách nhau dấu phẩy | `192.168.1.0/24` |
| `LAN_SUBNET` | Dải mạng nội bộ cho UFW | `192.168.1.0/24` |
| `DEV_PORTS` | Cổng ứng dụng cho phép (tuỳ chọn; trống = cả dải) | *(trống)* |
| `F2B_MAXRETRY` | Số lần sai tối đa trước khi chặn | `5` |
| `OUT_DIR` | Nơi xuất báo cáo + secret | `/root/vps-hardening-ket-qua` |

## Kết quả xuất ra

Thư mục `OUT_DIR` chứa:

- `bao-cao-vps-hardening.md` — báo cáo Markdown
- `bao-cao-vps-hardening.html` — báo cáo HTML
- `secret-files/` — tệp bí mật (quyền `700`) kèm `README-QUAN-TRONG.md`

## Lưu ý an toàn

- Giai đoạn `--ssh` dừng ngay nếu thiếu `PUB_KEY` — đây là hàng rào chống mất máy chủ.
- Sau khi chạy `--ssh`, mở phiên mới đăng nhập bằng khóa để xác nhận trước khi đóng phiên cũ.
- Nếu đứng ngoài dải `ALLOW_SSH_IPS`, SSH sẽ bị từ chối — kiểm tra kỹ danh sách IP trước khi chạy.
- Không đưa thư mục `secret-files/` lên kho mã nguồn công khai.
