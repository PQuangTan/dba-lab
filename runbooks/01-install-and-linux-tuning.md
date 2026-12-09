# Runbook 01: Cài đặt PostgreSQL 15/16, tách ổ đĩa `pg_wal` và tối ưu nhân Linux

> Áp dụng cho cụm lab: `pg-primary`, `pg-standby` (Ubuntu 24.04 LTS, PostgreSQL 16, đĩa dữ liệu `/mnt/data80g`).
> Quy ước SSH từ Windows 10 theo [GEMINI.md](../GEMINI.md): luôn dùng `ssh -o BatchMode=yes -o ConnectTimeout=5 <tên-máy> "..."`.

## Mục tiêu
- Chuẩn hóa cài đặt PostgreSQL 15/16 trên `pg-primary` và `pg-standby`.
- Di chuyển thư mục dữ liệu và/hoặc tách riêng thư mục `pg_wal` sang phân vùng độc lập (như `/mnt/data80g`) để giảm nghẽn I/O và tránh đầy phân vùng gốc `/`.
- Tối ưu các thông số nhân Linux (`vm.overcommit_memory`, `vm.swappiness`, giới hạn tài nguyên `limits` / `systemd`, tắt Transparent Huge Pages) phù hợp cho PostgreSQL.

## Các bước thực hiện

### Bước 1: Kiểm tra hiện trạng hệ thống & phân vùng lưu trữ
- Chạy script kiểm tra cấu hình nhân và ổ đĩa hiện tại ([linux-tuning-check.sh](../scripts/linux-tuning-check.sh)) trên `pg-primary` và `pg-standby`.
- Xác nhận dung lượng trống trên `/` và `/mnt/data80g`, cũng như mức RAM khả dụng (`pg-primary`: ~7.8Gi, `pg-standby`: ~1.9Gi).

### Bước 2: Cài đặt / Xác nhận phiên bản PostgreSQL 15/16
- Cài đặt `postgresql-16` (hoặc bổ sung kho APT PGDG nếu cần phiên bản 15/16 cụ thể).
- Xác nhận dịch vụ `postgresql@16-main.service` hoạt động và kiểm tra `data_directory` hiện tại.

### Bước 3: Tách ổ đĩa cho dữ liệu và `pg_wal`
- Tạo cấu trúc thư mục đích trên `/mnt/data80g` và phân quyền chuẩn `postgres:postgres` (`0700`).
- Dừng dịch vụ `postgresql@16-main` an toàn trước khi di chuyển dữ liệu.
- Di chuyển `pg_wal` sang phân vùng riêng (ví dụ `/mnt/data80g/pg_wal`) và tạo symbolic link từ `$PGDATA/pg_wal`, hoặc cập nhật `data_directory` trong cấu hình cluster.
- Khởi động lại dịch vụ PostgreSQL và xác nhận ghi/đọc bình thường.

### Bước 4: Tối ưu thông số nhân Linux
- Tạo tệp cấu hình `/etc/sysctl.d/99-postgresql.conf` với các thông số phù hợp phần cứng từng node (ví dụ `vm.swappiness=1` hoặc `10`, cân nhắc `vm.overcommit_memory` phù hợp với RAM 1.9Gi trên `pg-standby`).
- Áp dụng cấu hình sysctl (`sysctl --system`).
- Thiết lập tắt Transparent Huge Pages (`never` cho `enabled` và `defrag`) bền vững qua systemd service hoặc cấu hình khởi động.
- Cấu hình giới hạn `LimitNOFILE` / `limits.conf` cho user `postgres` hoặc drop-in systemd cho `postgresql@16-main.service`.

## Lệnh kiểm tra kết quả
- Kiểm tra lại toàn bộ thông số nhân Linux và điểm gắn `pg_wal` bằng script (truyền qua `stdin` từ máy Windows 10):
  ```powershell
  Get-Content .\scripts\linux-tuning-check.sh -Raw | ssh -o BatchMode=yes -o ConnectTimeout=5 pg-primary "bash -s"
  Get-Content .\scripts\linux-tuning-check.sh -Raw | ssh -o BatchMode=yes -o ConnectTimeout=5 pg-standby "bash -s"
  ```
- Kiểm tra trạng thái dịch vụ và thư mục `pg_wal` thực tế trong PostgreSQL:
  ```powershell
  ssh -o BatchMode=yes -o ConnectTimeout=5 pg-primary "systemctl status postgresql@16-main --no-pager; sudo -u postgres psql -c 'SHOW data_directory;'"
  ```

## Các lỗi thường gặp
- **Sai quyền thư mục trên `/mnt/data80g`**: PostgreSQL từ chối khởi động nếu `$PGDATA` hoặc `pg_wal` không thuộc về `postgres:postgres` hoặc có quyền rộng hơn `0700`/`0750`.
- **Quên dừng PostgreSQL trước khi di chuyển `pg_wal`**: Gây hỏng WAL hoặc sai lệch trạng thái checkpoint.
- **Đặt `vm.overcommit_memory=2` khi RAM nhỏ hoặc không có Swap (`pg-standby` 1.9Gi RAM)**: Dễ gây lỗi cấp phát bộ nhớ (`Cannot allocate memory`) nếu `shared_buffers` + kết nối vượt quá `RAM * overcommit_ratio`.
- **Sửa `/etc/security/limits.conf` nhưng không có tác dụng với dịch vụ systemd**: Các dịch vụ chạy bằng `systemd` trên Ubuntu 24.04 cần cấu hình qua `systemctl edit postgresql@16-main` (`LimitNOFILE=...`).
