---
name: backup-config
description: Kiểm tra và hướng dẫn cấu hình sao lưu (backup), WAL archiving và PITR cho cụm PostgreSQL 16 trên pg-primary, pg-standby và pg-backup.
---

# Workflow: Kiểm tra & Cấu hình Backup (`backup-config`)

## Quy tắc bắt buộc
- Tuân thủ [GEMINI.md](../../../GEMINI.md): mọi lệnh từ xa phải dùng cú pháp `ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "<câu-lệnh>"`.
- **Trước khi người dùng bấm duyệt chạy mỗi lệnh**, phải giải thích cặn kẽ từng câu lệnh, ý nghĩa từng tham số/cờ (`-`, `--`) và tác động dự kiến bằng tiếng Việt.
- Mặc định thực hiện **kiểm tra hiện trạng trước (chỉ đọc)**. Chỉ thay đổi cấu hình khi người dùng xác nhận phương án, và luôn sao lưu tệp cấu hình gốc trước khi sửa.

## Các bước thực hiện

### 1. Kiểm tra hiện trạng công cụ & lưu trữ trên `pg-backup`
- Kiểm tra hệ điều hành, các gói phần mềm backup đã cài (`pgbackrest`, `barman`, `postgresql-client`, `rsync`, `cron`...) và phiên bản.
- Kiểm tra ổ đĩa dữ liệu `/mnt/data80g` trên `pg-backup`: dung lượng còn trống, quyền sở hữu (`ls -ld /mnt/data80g`) và dữ liệu backup hiện có (nếu có).
- Kiểm tra kết nối mạng/SSH hoặc quyền truy cập PostgreSQL từ `pg-backup` tới `pg-primary` và `pg-standby`.

### 2. Kiểm tra cấu hình WAL & Archiving trên `pg-primary` và `pg-standby`
- Truy vấn các tham số PostgreSQL 16 liên quan tới backup & PITR qua `psql`:
  - `data_directory`
  - `wal_level`
  - `archive_mode`
  - `archive_command`
  - `archive_timeout`
  - `max_wal_senders`
  - `max_replication_slots`
  - `wal_keep_size`
  - `restore_command`
- Kiểm tra thống kê đẩy WAL: `SELECT archived_count, last_archived_wal, last_archived_time, failed_count, last_failed_wal, last_failed_time FROM pg_stat_archiver;`
- Kiểm tra tệp cấu hình `/etc/postgresql/16/main/postgresql.conf`, thư mục `/etc/postgresql/16/main/conf.d/` và quy tắc kết nối trong `/etc/postgresql/16/main/pg_hba.conf`.

### 3. Kiểm tra lịch chạy backup tự động và các bản backup hiện có
- Kiểm tra cron jobs (`/etc/crontab`, `/etc/cron.d/`, `crontab -l`) và systemd timers (`systemctl list-timers --all --no-pager`) trên cả 3 máy.
- Kiểm tra danh sách, thời gian tạo và kích thước các bản backup hiện lưu tại `/mnt/data80g` trên `pg-backup` (hoặc công cụ quản lý backup tương ứng nếu đã cài).

### 4. Đánh giá và đề xuất phương án (chưa sửa đổi hệ thống)
Dựa trên kết quả kiểm tra thực tế, trình bày cho người dùng:
- Những hạng mục đã đạt và những điểm còn thiếu (ví dụ: chưa bật `archive_mode`, chưa có lịch backup tự động về `pg-backup:/mnt/data80g`, chưa cấu hình user/quyền backup trong `pg_hba.conf`).
- Đề xuất phương án phù hợp với môi trường lab (như `pg_basebackup` + WAL archiving sang `pg-backup`, hoặc cài `pgBackRest`).

### 5. Áp dụng cấu hình & Kiểm chứng (chỉ thực hiện khi người dùng yêu cầu)
- Tạo bản sao lưu tệp cấu hình gốc có dấu thời gian trước khi chỉnh sửa (ví dụ `.bak`).
- Áp dụng cấu hình mới (cập nhật `conf.d/`, `pg_hba.conf`, hoặc cấu hình trên `pg-backup`).
- Tải lại (`reload`) hoặc khởi động lại (`restart` — cần thông báo rõ cho người dùng nếu tham số yêu cầu restart như `archive_mode` hoặc `wal_level`).
- Chạy kiểm chứng thực tế:
  - Ép chuyển WAL (`SELECT pg_switch_wal();`) và kiểm tra `pg_stat_archiver` tăng `archived_count` thành công.
  - Kiểm tra tệp WAL/backup xuất hiện đầy đủ trong `/mnt/data80g` trên `pg-backup`.
