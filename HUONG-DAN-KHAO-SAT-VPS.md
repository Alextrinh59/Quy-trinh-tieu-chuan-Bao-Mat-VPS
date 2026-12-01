# Hướng dẫn chạy khảo sát bảo mật VPS

Script `vps-khao-sat.sh` quét hiện trạng bảo mật của một VPS đã hoạt động (chỉ đọc, không thay đổi hệ thống), rồi cho biết hạng mục nào đạt, hạng mục nào thiếu.

## 1. Quyền chạy

Phải chạy với **quyền sudo (hoặc root)**:

```bash
sudo bash vps-khao-sat.sh
```

Một số lệnh kiểm tra cần quyền quản trị mới đọc được: `sshd -T`, `ufw status`, `fail2ban-client`, `/etc/restic.env`. Chạy không có sudo thì các hạng mục này sẽ hiển thị "không đọc được" và bị đánh dấu **THIẾU** sai.

## 2. Chạy khảo sát

```bash
sudo bash vps-khao-sat.sh
```

- Script chỉ **đọc**, không cài đặt hay thay đổi gì trên máy chủ.
- Kết quả in ra màn hình.
- Đồng thời xuất hai báo cáo vào thư mục `~/vps-khao-sat-ket-qua/`:
  - `bao-cao-khao-sat.md`
  - `bao-cao-khao-sat.html`

## 3. Đọc kết quả

Mỗi hạng mục có một trong hai trạng thái:

| Trạng thái | Ý nghĩa |
| :--- | :--- |
| **ĐẠT** | Hạng mục đã được cấu hình đúng quy chuẩn |
| **THIẾU** | Hạng mục chưa có hoặc cấu hình chưa đầy đủ |

**Đề xuất xử lý** (hạng mục nào thiếu thì bổ sung bằng lệnh nào) được ghi sẵn ở cuối màn hình và trong phần "Khuyến nghị" của hai file báo cáo — mỗi hạng mục thiếu đi kèm lệnh `vps-harden.sh` tương ứng, cùng một lệnh gộp để chạy một lần.

## 4. Lưu ý

- Trước khi chạy lệnh bổ sung liên quan SSH hoặc tường lửa, **mở sẵn console dự phòng** và giữ 2 phiên SSH đang mở.
- Giai đoạn bổ sung SSH sẽ dừng nếu chưa đặt biến `PUB_KEY` — đây là hàng rào chống mất kết nối.
- Không đưa các tệp trong thư mục `secret-files/` lên kho mã nguồn công khai.
