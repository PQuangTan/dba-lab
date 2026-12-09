# Runbook 03: Cấu hình Backup (`pg_basebackup`), WAL Archiving và Khôi phục PITR

> Áp dụng cho cụm lab: `pg-primary`, `pg-standby` và node lưu trữ `pg-backup` (ổ `/mnt/data80g` ~79G).
> Quy ước SSH từ Windows 10 theo [GEMINI.md](../GEMINI.md): luôn dùng `ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "..."`.

## Mục tiêu
- Cấu hình lưu trữ WAL liên tục (WAL Archiving) từ `pg-primary` sang phân vùng `/mnt/data80g` trên `pg-backup`.
- Thiết lập quy trình sao lưu toàn bộ cơ sở dữ liệu định kỳ bằng `pg_basebackup` (hoặc công cụ backup chuyên dụng) lưu trên `pg-backup`.
- Thực hành quy trình khôi phục theo mốc thời gian (Point-In-Time Recovery — PITR) để kiểm chứng khả năng phục hồi dữ liệu khi xóa nhầm bảng/dữ liệu.

## Các bước thực hiện

### Bước 1: Chuẩn bị hạ tầng lưu trữ trên `pg-backup`
- Tạo cấu trúc thư mục lưu base backup và WAL archive trong `/mnt/data80g` trên `pg-backup` (ví dụ `/mnt/data80g/backups/base` và `/mnt/data80g/backups/wal_archive`).
- Thiết lập cơ chế truyền tệp an toàn từ `pg-primary` sang `pg-backup` (ví dụ SSH key không mật khẩu cho user `postgres` dùng `scp`/`rsync`, hoặc NFS mount).
- Kiểm tra quyền ghi và dung lượng trống tại `/mnt/data80g` trên `pg-backup`.

### Bước 2: Kích hoạt WAL Archiving trên `pg-primary`
- Cấu hình các tham số trong `/etc/postgresql/16/main/conf.d/backup.conf`:
  - `wal_level = replica`
  - `archive_mode = on`
  - `archive_command = '...'` (đẩy tệp `%p` / `%f` sang `pg-backup` và trả mã thoát `0` khi thành công)
  - `archive_timeout` (tùy chọn cho môi trường ít giao dịch)
- Khởi động lại `postgresql@16-main` trên `pg-primary` (vì thay đổi `archive_mode` yêu cầu restart).
- Ép chuyển WAL (`pg_switch_wal()`) để kiểm tra tệp WAL đầu tiên được đẩy thành công sang `pg-backup`.

### Bước 3: Chạy `pg_basebackup` định kỳ về `pg-backup`
- Mở quyền trong `pg_hba.conf` trên `pg-primary` (hoặc lấy backup từ `pg-standby` để giảm tải primary) cho phép `pg-backup` kết nối dạng `replication`.
- Chạy `pg_basebackup` trên `pg-backup` lưu thành thư mục hoặc gói nén `.tar.gz` có gắn nhãn thời gian (ví dụ `-D /mnt/data80g/backups/base/<timestamp> -Ft -z -P`).
- Thiết lập lịch chạy tự động (cron hoặc systemd timer) và chính sách dọn dẹp backup/WAL cũ.

### Bước 4: Diễn tập khôi phục theo mốc thời gian (PITR)
- Ghi nhận mốc thời gian mục tiêu (`recovery_target_time`) trước một sự cố giả lập (như `DROP TABLE` nhầm).
- Giải nén bản `pg_basebackup` gần nhất trước mốc sự cố vào thư mục khôi phục thử nghiệm (hoặc dừng PostgreSQL trên node thực hành khôi phục).
- Tạo tệp `recovery.signal` và cấu hình `restore_command`, `recovery_target_time`, `recovery_target_action = 'promote'` trong cấu hình PostgreSQL.
- Khởi động PostgreSQL, theo dõi log quá trình replay WAL tới đúng mốc thời gian và kiểm tra dữ liệu đã được khôi phục nguyên vẹn.

## Lệnh kiểm tra kết quả
- Kiểm tra trạng thái tiến trình đẩy WAL trên `pg-primary`:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-primary "sudo -u postgres psql -c 'SELECT archived_count, last_archived_wal, last_archived_time, failed_count, last_failed_wal, last_failed_time FROM pg_stat_archiver;'"
  ```
- Kiểm tra tệp WAL archive và bản base backup hiện có trên `pg-backup`:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-backup "ls -lh /mnt/data80g/backups/base /mnt/data80g/backups/wal_archive | head -n 40; df -h /mnt/data80g"
  ```

## Các lỗi thường gặp
- **`archive_command` thất bại liên tục (`failed_count` tăng nhanh)**: Do thiếu SSH key của user `postgres` sang `pg-backup`, host key chưa được `known_hosts` tin cậy, hoặc thiếu quyền ghi ở thư mục đích trên `pg-backup`.
- **Đầy thư mục `pg_wal` trên `pg-primary`**: PostgreSQL giữ lại WAL chưa archive được trong `pg_wal/archive_status/*.ready`; khi `archive_command` lỗi kéo dài sẽ làm cạn dung lượng đĩa.
- **Khôi phục PITR bị vượt quá mốc thời gian hoặc báo sai timeline**: Chọn bản `pg_basebackup` chụp *sau* thời điểm muốn khôi phục, hoặc thiếu các tệp WAL trung gian / `.history` trong `wal_archive`.
- **Quên xóa hoặc cấu hình sai `recovery_target_action`**: Sau khi replay xong, PostgreSQL giữ ở trạng thái pause (không cho ghi) nếu không đặt `recovery_target_action = 'promote'` hoặc gọi `pg_wal_replay_resume()`.
