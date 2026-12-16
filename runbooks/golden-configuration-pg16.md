# Golden Configuration Checklist — PostgreSQL 16 (Production Baseline)

 **Phạm vi:** Giai đoạn 1 (Lab 1.1 & Lab 1.2) — Chuẩn hóa OS, Storage, Network Security & RBAC.  
 **Người thực hiện:** `Phan Quang Tấn`  
 **Ngày cập nhật:** `2026-12-15`

---

## 1. Thông tin tổng quan môi trường (Baseline)

- **Hệ điều hành:** `Ubuntu 24.04 LTS`
- **Phiên bản PostgreSQL:** `PostgreSQL 16.16 (PGDG Repository)`
- **Kiến trúc cụm:**

| Node | Vai trò | IP | Phân vùng Disk |
| --- | --- | --- | --- |
| `pg-primary` | Primary DB | `192.168.1.74` | `OS + WAL: /dev/sda2 (20GB, ext4); Data: /dev/sdb1 (80GB, ext4)` |
| `pg-standby` | Standby DB | `192.168.1.77` | `OS + WAL: /dev/sda2 (20GB, ext4); Data: /dev/sdb1 (80GB, ext4)` |
| `pg-backup` | Backup & Monitor | `192.168.1.78` | `OS: /dev/sda2 (20GB, ext4); /dev/sdb1 (80GB, ext4)` |

---

## 2. Chuẩn hóa Storage & Cài đặt PostgreSQL (Lab 1.1)

| Hạng mục | Giá trị chuẩn | Lý do / Rủi ro nếu sai | Lệnh kiểm chứng |
| --- | --- | --- | --- |
| **Phân vùng Base Data (`PGDATA`)** | `/mnt/data80g/pgdata` trên ổ `/dev/sdb1`, owner `postgres:postgres`, quyền `700` | Tách dữ liệu bảng/index (Random I/O, dung lượng lớn) sang ổ riêng 80GB và tách khỏi thư mục `lost+found` của `ext4`. Quyền `700` là yêu cầu bắt buộc để PostgreSQL khởi động an toàn. | `df -hT /mnt/data80g` và `ls -ld /mnt/data80g/pgdata` |
| **Phân vùng `pg_wal` riêng** | `/var/lib/postgresql/wal_data` trên `/dev/sda2` (`/`), symlink từ `/mnt/data80g/pgdata/pg_wal` (tạo bằng `pg_createcluster --waldir=...`), owner `postgres:postgres`, quyền `700` | Tách luồng ghi tuần tự (Sequential I/O) của WAL ra khỏi ổ chứa Data (Random I/O) giúp giảm tranh chấp I/O khi commit. | `ls -la /mnt/data80g/pgdata/pg_wal` và `sudo -u postgres psql -c "SELECT pg_switch_wal();"` |
| **Cấu hình `/etc/fstab`** | `UUID=UUID_CUA_SDB1 /mnt/data80g ext4 defaults,noatime 0 2` | Dùng `UUID` đảm bảo ổ Data tự động mount đúng sau reboot. Tùy chọn `noatime` tắt ghi dấu thời gian đọc file, giảm I/O thừa. | `grep -v '^#' /etc/fstab` và `findmnt /mnt/data80g` |
| **Nguồn cài đặt PostgreSQL** | Official PGDG Repository (`apt.postgresql.org`), gói `postgresql-16` + `postgresql-contrib-16` (cài trên `pg_primary`, `pg_standby`; không cài trên `pg_backup`) | Luôn nhận bản vá bảo mật, minor release mới nhất và bộ extension chuẩn từ cộng đồng PostgreSQL. | `psql --version` |
| **Trạng thái cụm (Cluster)** | Cụm `16 main` tạo mới qua `pg_createcluster` (sau khi tắt `pg_dropcluster --stop 16 main`), trạng thái `online`, Data directory `/mnt/data80g/pgdata` | Đảm bảo cluster khởi tạo sạch với đúng đường dẫn `--datadir` và `--waldir`, không còn dữ liệu ở đường dẫn mặc định cũ. | `pg_lsclusters` và `systemctl status postgresql@16-main` |

---

## 3. Cấu hình Hệ điều hành — Kernel, THP & Resource Limits (Lab 1.1)

| Tham số / Hạng mục | Giá trị chuẩn | File cấu hình | Lý do / Rủi ro nếu sai | Lệnh kiểm chứng |
| --- | --- | --- | --- | --- |
| `vm.overcommit_memory` | `2` | `/etc/sysctl.conf` | Tắt cơ chế cấp phát thêm Ram vượt ngưỡng thực của Linux, chặn tiến trình OMM-Killer diệt tiến trình cha postmaster | `sudo sysctl vm.overcommit_memory` |
| `vm.overcommit_ratio` | `80` | `/etc/sysctl.conf` | Giảm tổng RAM cấp phát tối đa bằng `Swap + 80%RAM`, để lại 20% RAM cho OS và các tiến trình khác | `sudo sysctl vm.overcommit_ratio` |
| `vm.swappiness` | `1` | `/etc/sysctl.conf` | Ép buộc hệ điều hành giữ dữ liệu trên RAM, chỉ đẩy xuống Swap khi thật sự sát ngưỡng hết RAM | `sudo sysctl vm.swappiness` |
| Transparent Huge Pages (THP) | `madvise / never` | `/etc/systemd/system/disable-thp.service` | Tắt THP trên Linux giảm thiểu tình trạng giật lag đột ngột và lãng phí RAM (do cơ chế tự động gộp bộ nhớ 4KB thành 2MB). | `cat /sys/kernel/mm/transparent_hugepage/enabled`, `systemctl status disable-thp` và `cat /sys/kernel/mm/transparent_hugepage/enabled /sys/kernel/mm/transparent_hugepage/defrag` |
| `nofile` (Max open files) | `65536` | `/etc/security/limits.conf` và `/etc/systemd/system/postgresql@16-main.service.d/override.conf` | Cho phép user `postgres` mở đồng thời 65536 file dữ liệu và socket mạng| `grep -E 'Max open files\|Max processes' /proc/$(pgrep -o -u postgres postgres)/limits` |
| `nproc` (Max processes) | `32768` | `/etc/security/limits.conf` và `/etc/systemd/system/postgresql@16-main.service.d/override.conf` | Cho phép mở tối đa 32768 tiến trình con phục vụ các kết nối | `grep -E 'Max open files\|Max processes' /proc/$(pgrep -o -u postgres postgres)/limits` |

---

## 4. Bảo mật tầng mạng & Xác thực — `pg_hba.conf` (Lab 1.2)

### 4.1. Nguyên tắc cấu hình
- **Thứ tự đánh giá rule:** `Đọc file pg_hba.conf từ trên xuống dưới. Gặp dòng phù hợp nó áp dụng dòng đó và bỏ qua các dòng còn lại`
- **Chuẩn mã hóa mật khẩu (`password_encryption`):** 
**Giá trị:** `scram-sha-256`
**Lệnh kiểm chứng:**`SHOW password_encryption`
- **Chính sách đối với user `postgres`:** `Chặn qua mạng, chỉ cho local/peer`

### 4.2. Quy hoạch `pg_hba.conf` chuẩn

| Thứ tự | Type | Database | User | Address (CIDR) | Method | Mục đích (App / Analytics / Admin) |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | `host` | `all` | `postgres` | `0.0.0.0/0` | `reject` | `Chặn postgres qua mạng IPv4` |
| 2 | `host` | `all` | `postgres` | `::/0` | `reject` | `Chặn postgres qua mạng IPv6` |
| 3 | `local` | `all` | `postgres` | — | `peer` | `Quản trị nội bộ` |
| 4 |  `host` | `all` | `+migration_deployer` | `192.168.1.74/32` | `scram-sha-256` | `Admin` |
| 5 | `host` | `all` | `+app_readwrite` | `192.168.1.0/25` | `scram-sha-256` | `App` |
| 6 | `host` | `all` | `+app_readwrite` | `192.168.1.128/25` | `reject` | `App` |
| 7 | `host` | `all` | `+app_readonly` | `192.168.1.128/25` | `scram-sha-256` | `Analytics` |

**Lệnh kiểm chứng:**
- **Truy vấn pg_hba_file_rules** 
```sql
SELECT line_number, type, database, user_name, address, auth_method, error
FROM pg_hba_file_rules
ORDER BY line_number;
```
- **Lệnh test kết nối bị chặn/được phép:**
`psql -h 192.168.1.74 -U postgres -c "SELECT 1;"`
---

## 5. Ma trận phân quyền RBAC & Default Privileges (Lab 1.2)

### 5.1. Ma trận quyền theo Role

| Role | Mục đích | Database (`CONNECT`) | Schema (`USAGE` / `CREATE`) | Table (`SELECT` / `DML`) | Sequence | DDL (`CREATE`/`ALTER`/`DROP`) |
| --- | --- | --- | --- | --- | --- | --- |
| `app_readonly` | Các tác vụ báo cáo, xuất báo cáo, kết nối công cụ phân tích dữ liệu | `Có` | `Chỉ USAGE (Không CREATE)` | `Chỉ SELECT` | `Không` | `Không` |
| `app_readwrite` | Cấp quyền cho backend hoạt động những tính năng hằng ngày | `Có` | `Chỉ USAGE (Không CREATE)` | `SELECT, INSERT, UPDATE, DELETE` | `Có` | `Không` |
| `migration_deployer` | Tách biệt việc cập nhật cấu trúc database ra khỏi luồng chạy thường trực | `Có` | `USAGE + CREATE` | `Toàn quyền (Owner)` | `Toàn quyền (Owner)` | `Có (Owner)` |

### 5.2. Cơ chế `ALTER DEFAULT PRIVILEGES`
- **Mục tiêu:** `Lệnh GRANT chỉ có tác động lên bảng hoặc sequence đã tồn tại tại ngay lúc chạy lệnh. Cơ chế ALTER DEFAULT PRIVILEGES dùng để cấp quyền cho các đối tượng sẽ được tạo ra sau này.`
- **Câu lệnh áp dụng:**
  ```sql
    ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app 
        GRANT SELECT ON TABLES TO app_readonly;

    ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app
        GRANT INSERT, UPDATE, DELETE ON TABLES TO app_readwrite;
    
    ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app
        GRANT USAGE, SELECT ON SEQUENCES TO app_readwrite;
  ```
- **Lệnh kiểm chứng:** `\du, \dn+, \ddp, \dp app.*, \drg`

---

## 6. Checklist nghiệm thu nhanh (Pre-Production Sign-off)

- [ ] `pg_wal` đã được mount trên phân vùng riêng và khai báo bằng UUID trong `/etc/fstab`.
- [ ] PostgreSQL 16 cài từ PGDG repository, service hoạt động ổn định.
- [ ] Các thông số `sysctl` (`overcommit_memory`, `overcommit_ratio`, `swappiness`) đã có hiệu lực.
- [ ] THP đã được đặt về `madvise` hoặc `never` và giữ nguyên sau reboot.
- [ ] Tiến trình PostgreSQL đang chạy đã nhận đúng giới hạn `nofile` và `nproc`.
- [ ] `pg_hba.conf` chặn hoàn toàn `postgres` từ xa, bắt buộc `scram-sha-256` và giới hạn đúng CIDR.
- [ ] Ma trận RBAC và `ALTER DEFAULT PRIVILEGES` đã được thiết lập và kiểm chứng auto-grant thành công (xem thêm `runbooks/rbac-auto-grant-evidence.md`).
