# Hướng dẫn Cài đặt Lab 1.1: Chuẩn hóa Storage, OS & Triển khai PostgreSQL 16

> **Nguồn tham chiếu:** `runbooks/golden-configuration-pg16.md`  
> **Môi trường áp dụng:** Ubuntu 24.04 LTS — `pg-primary` (`192.168.1.74`) và `pg-standby` (`192.168.1.77`)  
> *(Lưu ý: Node `pg-backup` (`192.168.1.78`) không cài PostgreSQL Server trong Lab này).*

---

## Tổng quan kiến trúc Storage mục tiêu

| Node | Vai trò | IP | Phân vùng OS + WAL (`/dev/sda2`) | Phân vùng Data (`/dev/sdb1`) |
| --- | --- | --- | --- | --- |
| `pg-primary` | Primary DB | `192.168.1.74` | 20GB (`ext4`) — chứa `/var/lib/postgresql/wal_data` | 80GB (`ext4`) — mount tại `/mnt/data80g`, chứa `/mnt/data80g/pgdata` |
| `pg-standby` | Standby DB | `192.168.1.77` | 20GB (`ext4`) — chứa `/var/lib/postgresql/wal_data` | 80GB (`ext4`) — mount tại `/mnt/data80g`, chứa `/mnt/data80g/pgdata` |

---

## Bước 1: Chuẩn hóa phân vùng đĩa Data (`/dev/sdb1`) & `/etc/fstab`

### 1.1. Bản chất & Lý do
- **Tại sao phải tách ổ đĩa?** Dữ liệu bảng/index (`PGDATA`) phát sinh nhiều **Random I/O** và chiếm dung lượng lớn, trong khi WAL (`pg_wal`) là luồng ghi tuần tự (**Sequential I/O**). Tách hai luồng này ra hai thiết bị lưu trữ riêng giúp giảm tranh chấp I/O khi commit.
- **Tại sao dùng `UUID` và `noatime` trong `/etc/fstab`?**
  - Tên thiết bị (`/dev/sdb1`) có thể thay đổi sau khi reboot nếu gắn thêm ổ đĩa; `UUID` là định danh duy nhất của filesystem nên luôn mount đúng ổ.
  - Tùy chọn `noatime` tắt việc cập nhật dấu thời gian đọc file (*access time*) mỗi lần đọc dữ liệu, giúp loại bỏ hàng loạt thao tác ghi đĩa thừa.

### 1.2. Các lệnh thực hiện

1. **Kiểm tra ổ đĩa và tạo phân vùng `/dev/sdb1` (nếu `/dev/sdb` chưa được phân vùng):**
   ```bash
   lsblk -f
   ```
   - `-f` (`--fs`): Hiển thị thêm thông tin filesystem, nhãn và `UUID`.

   Nếu `/dev/sdb` chưa có phân vùng `sdb1`, tạo phân vùng và format `ext4`:
   ```bash
   sudo parted -s /dev/sdb mklabel gpt
   sudo parted -s /dev/sdb mkpart primary ext4 0% 100%
   sudo mkfs.ext4 /dev/sdb1
   ```
   - `parted -s`: Chạy chế độ script không hỏi tương tác.
   - `mklabel gpt`: Tạo bảng phân vùng chuẩn GPT.
   - `mkpart primary ext4 0% 100%`: Tạo 1 phân vùng chiếm trọn 100% dung lượng ổ `/dev/sdb`.
   - `mkfs.ext4`: Định dạng phân vùng theo hệ thống tập tin `ext4`.

2. **Tạo thư mục mount point và lấy `UUID` của `/dev/sdb1`:**
   ```bash
   sudo mkdir -p /mnt/data80g
   sudo blkid /dev/sdb1
   ```
   - `mkdir -p`: Tạo thư mục (không báo lỗi nếu đã tồn tại).
   - `blkid`: Tra cứu `UUID` và loại filesystem của phân vùng.

3. **Cấu hình tự động mount trong `/etc/fstab`:**
   Mở file `/etc/fstab` bằng `sudo nano /etc/fstab` và thêm dòng sau (thay `UUID_CUA_SDB1` bằng UUID thật từ bước trên):
   ```text
   UUID=UUID_CUA_SDB1  /mnt/data80g  ext4  defaults,noatime  0  2
   ```
   - `0` (dump): Tắt tiện ích sao lưu `dump` cũ.
   - `2` (pass): Kiểm tra lỗi đĩa (`fsck`) sau phân vùng gốc `/` (phân vùng `/` là `1`).

4. **Mount theo `/etc/fstab` và kiểm chứng:**
   ```bash
   sudo mount -a
   grep -v '^#' /etc/fstab
   findmnt /mnt/data80g
   df -hT /mnt/data80g
   ```
   - `mount -a`: Mount toàn bộ các mục khai báo trong `/etc/fstab` (nếu cấu hình sai cú pháp sẽ báo lỗi ngay tại đây trước khi reboot).
   - `df -hT`: Hiển thị dung lượng dễ đọc (`-h`) kèm kiểu filesystem (`-T`).

---

## Bước 2: Cài đặt PostgreSQL 16 từ Official PGDG Repository

### 2.1. Bản chất & Lý do
- Repository mặc định của Ubuntu thường giữ phiên bản PostgreSQL cũ hơn và cập nhật chậm.
- Cài đặt từ **PGDG Repository (`apt.postgresql.org`)** đảm bảo luôn nhận được bản vá bảo mật, minor release mới nhất (ví dụ `16.16`) và đầy đủ gói mở rộng chuẩn (`postgresql-contrib-16`).

### 2.2. Các lệnh thực hiện (trên `pg-primary` và `pg-standby`)

1. **Cài gói công cụ quản trị PGDG và thêm repository chính thức:**
   ```bash
   sudo apt update
   sudo apt install -y postgresql-common
   sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
   ```
   - `-y`: Tự động xác nhận cài đặt / thêm kho lưu trữ mà không chờ nhập `Yes`.
   - Script `apt.postgresql.org.sh`: Tự động tải GPG key chính thức của PostgreSQL và cấu hình file source list cho APT.

2. **Cài đặt PostgreSQL 16 và gói `contrib`:**
   ```bash
   sudo apt update
   sudo apt install -y postgresql-16 postgresql-contrib-16
   ```
   - `postgresql-16`: Bộ máy cơ sở dữ liệu lõi PostgreSQL 16.
   - `postgresql-contrib-16`: Bộ extension bổ trợ chuẩn (như `pg_stat_statements`, `pg_trgm`, `uuid-ossp`...).

3. **Kiểm chứng phiên bản:**
   ```bash
   psql --version
   ```

---

## Bước 3: Tách `PGDATA` và `pg_wal` khi khởi tạo Cluster

### 3.1. Bản chất & Lý do
- Khi vừa cài `postgresql-16`, Ubuntu tự tạo cụm `16 main` mặc định tại `/var/lib/postgresql/16/main` (nằm chung trên ổ OS). Ta cần xóa cụm mặc định này để khởi tạo lại sạch sẽ với đúng kiến trúc lưu trữ.
- **Tại sao đặt `PGDATA` tại `/mnt/data80g/pgdata` thay vì `/mnt/data80g`?** Phân vùng `ext4` mới tạo luôn có sẵn thư mục hệ thống `lost+found`. Nếu dùng trực tiếp `/mnt/data80g`, lệnh `initdb` sẽ báo lỗi thư mục không rỗng.
- **Tại sao bắt buộc quyền `700` (`drwx------`) và owner `postgres:postgres`?** Đây là cơ chế bảo vệ của PostgreSQL nhằm ngăn các user Linux khác đọc/ghi trực tiếp file dữ liệu thô; nếu quyền rộng hơn (ví dụ `755`), PostgreSQL sẽ từ chối khởi động.

### 3.2. Các lệnh thực hiện

1. **Xóa cụm mặc định ban đầu:**
   ```bash
   sudo pg_dropcluster --stop 16 main
   ```
   - `--stop`: Dừng tiến trình PostgreSQL trước khi xóa cluster `16 main`.

2. **Tạo thư mục Data và thư mục WAL, cấp quyền chuẩn:**
   ```bash
   sudo mkdir -p /mnt/data80g/pgdata /var/lib/postgresql/wal_data
   sudo chown -R postgres:postgres /mnt/data80g/pgdata /var/lib/postgresql/wal_data
   sudo chmod 700 /mnt/data80g/pgdata /var/lib/postgresql/wal_data
   ```
   - `chown -R postgres:postgres`: Đổi chủ sở hữu đệ quy cho user và group `postgres`.
   - `chmod 700`: Chỉ cho phép chủ sở hữu (`postgres`) đọc, ghi, truy cập thư mục.

3. **Khởi tạo lại Cluster `16 main` với `--datadir` và `--waldir` riêng biệt:**
   ```bash
   sudo pg_createcluster 16 main \
     --datadir=/mnt/data80g/pgdata \
     -- --waldir=/var/lib/postgresql/wal_data
   ```
   - `--datadir=...`: Chỉ định đường dẫn lưu trữ dữ liệu chính (`PGDATA`).
   - `--`: Dấu phân cách báo cho `pg_createcluster` truyền các tham số phía sau trực tiếp xuống lệnh `initdb`.
   - `--waldir=...`: Bảo `initdb` đặt toàn bộ file WAL tại `/var/lib/postgresql/wal_data` và tự tạo symbolic link từ `/mnt/data80g/pgdata/pg_wal` trỏ sang.

4. **Khởi động Cluster và bật tự chạy cùng hệ thống:**
   ```bash
   sudo systemctl enable --now postgresql@16-main
   ```
   - `enable --now`: Vừa kích hoạt khởi động cùng OS, vừa khởi động ngay lập tức.

5. **Kiểm chứng Cluster, quyền thư mục và symlink WAL:**
   ```bash
   pg_lsclusters
   systemctl status postgresql@16-main --no-pager
   ls -ld /mnt/data80g/pgdata /var/lib/postgresql/wal_data
   ls -la /mnt/data80g/pgdata/pg_wal
   sudo -u postgres psql -c "SELECT pg_switch_wal();"
   ```
   - Kỳ vọng: `pg_lsclusters` báo `online` với Data directory là `/mnt/data80g/pgdata`; `ls -la .../pg_wal` hiển thị symlink `pg_wal -> /var/lib/postgresql/wal_data`; lệnh `pg_switch_wal()` trả về LSN thành công.

---

## Bước 4: Tinh chỉnh Kernel Parameters (`/etc/sysctl.conf`)

### 4.1. Bản chất & Lý do
- **`vm.overcommit_memory = 2`**: Tắt cơ chế cấp phát RAM ảo vượt quá dung lượng thật của Linux. Nếu để mặc định (`0`), khi thiếu RAM, Linux **OOM-Killer** có thể đột ngột giết tiến trình cha `postmaster`, làm sập toàn bộ database.
- **`vm.overcommit_ratio = 80`**: Quy định tổng bộ nhớ được phép cam kết tối đa bằng `Swap + 80% RAM`, chừa lại 20% RAM dự phòng cho hệ điều hành và các dịch vụ nền.
- **`vm.swappiness = 1`**: Ép kernel ưu tiên giữ dữ liệu PostgreSQL trên RAM, chỉ đẩy ra Swap khi thực sự cạn RAM (tránh tình trạng tráo trang ra ổ đĩa gây tụt hiệu năng nghiêm trọng).

### 4.2. Các lệnh thực hiện

1. **Thêm tham số vào `/etc/sysctl.conf`:**
   Mở file bằng `sudo nano /etc/sysctl.conf` và thêm vào cuối file:
   ```ini
   # PostgreSQL Production Tuning
   vm.overcommit_memory = 2
   vm.overcommit_ratio = 80
   vm.swappiness = 1
   ```

2. **Nạp cấu hình vào Kernel và kiểm chứng:**
   ```bash
   sudo sysctl -p
   sudo sysctl vm.overcommit_memory vm.overcommit_ratio vm.swappiness
   ```
   - `sysctl -p`: Đọc lại `/etc/sysctl.conf` và áp dụng ngay lập tức mà không cần reboot.

---

## Bước 5: Tắt Transparent Huge Pages (THP) bền vững qua Reboot

### 5.1. Bản chất & Lý do
- Linux mặc định bật THP để tự động gom các trang nhớ 4KB thành 2MB. Với cơ sở dữ liệu truy cập ngẫu nhiên như PostgreSQL, quá trình tự động gom/chống phân mảnh (defrag) này gây ra **độ trễ giật cục (latency spikes)** và lãng phí RAM.
- Ghi trực tiếp vào `/sys/kernel/mm/transparent_hugepage/...` chỉ có tác dụng tạm thời và sẽ bị reset khi khởi động lại máy. Do đó cần tạo một `systemd` service để tự động thiết lập `never` (hoặc `madvise`) mỗi khi boot.

### 5.2. Các lệnh thực hiện

1. **Tạo systemd unit `/etc/systemd/system/disable-thp.service`:**
   Mở file bằng `sudo nano /etc/systemd/system/disable-thp.service` với nội dung:
   ```ini
   [Unit]
   Description=Disable Transparent Huge Pages (THP) for PostgreSQL
   DefaultDependencies=no
   After=sysinit.target local-fs.target
   Before=postgresql.service postgresql@16-main.service

   [Service]
   Type=oneshot
   ExecStart=/bin/sh -c 'echo never > /sys/kernel/mm/transparent_hugepage/enabled && echo never > /sys/kernel/mm/transparent_hugepage/defrag'

   [Install]
   WantedBy=basic.target
   ```
   - `Type=oneshot`: Chạy một lần duy nhất khi khởi động để thiết lập giá trị rồi kết thúc.
   - `Before=postgresql...`: Đảm bảo THP được tắt trước khi PostgreSQL khởi chạy.

2. **Kích hoạt service và kiểm chứng:**
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl enable --now disable-thp.service
   systemctl status disable-thp.service --no-pager
   cat /sys/kernel/mm/transparent_hugepage/enabled /sys/kernel/mm/transparent_hugepage/defrag
   ```
   - Kỳ vọng: Giá trị nằm trong dấu ngoặc vuông là `[never]` (hoặc `[madvise]` nếu cấu hình `madvise`).

---

## Bước 6: Cấu hình giới hạn tài nguyên tiến trình (`nofile`, `nproc`)

### 6.1. Bản chất & Lý do
- **`nofile = 65536`**: Giới hạn số file mở đồng thời (mỗi bảng, index, file WAL và mỗi kết nối mạng socket đều tính là 1 file descriptor). Mức mặc định `1024` rất dễ gây lỗi `Too many open files` trên môi trường Production.
- **`nproc = 32768`**: Giới hạn số tiến trình/luồng tối đa mà user `postgres` được tạo (phục vụ các kết nối và background worker).
- **Tại sao phải cấu hình ở CẢ `limits.conf` VÀ `systemd override`?**
  - `/etc/security/limits.conf` chỉ áp dụng cho phiên đăng nhập tương tác (PAM/SSH/su).
  - Các dịch vụ chạy qua `systemd` (như `postgresql@16-main`) **bỏ qua** `limits.conf`, nên bắt buộc phải tạo file override riêng cho `systemd`.

### 6.2. Các lệnh thực hiện

1. **Cấu hình `/etc/security/limits.conf`:**
   Mở file bằng `sudo nano /etc/security/limits.conf` và thêm vào cuối file:
   ```text
   postgres soft nofile 65536
   postgres hard nofile 65536
   postgres soft nproc  32768
   postgres hard nproc  32768
   ```

2. **Tạo systemd drop-in override cho `postgresql@16-main`:**
   ```bash
   sudo mkdir -p /etc/systemd/system/postgresql@16-main.service.d
   ```
   Tạo file `/etc/systemd/system/postgresql@16-main.service.d/override.conf` bằng `sudo nano` với nội dung:
   ```ini
   [Service]
   LimitNOFILE=65536
   LimitNPROC=32768
   ```

3. **Nạp lại systemd, khởi động lại PostgreSQL và kiểm chứng trên tiến trình đang chạy:**
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl restart postgresql@16-main
   grep -E 'Max open files|Max processes' /proc/$(pgrep -o -u postgres postgres)/limits
   ```
   - `pgrep -o -u postgres postgres`: Tìm PID cũ nhất (`-o`, tức tiến trình cha `postmaster`) của user `postgres`.
   - `/proc/<PID>/limits`: Đọc giới hạn tài nguyên thực tế mà kernel đang áp lên tiến trình PostgreSQL.
   - Kỳ vọng: `Max open files` = `65536` và `Max processes` = `32768`.

---

## Checklist nghiệm thu nhanh Lab 1.1

- [ ] `/dev/sdb1` đã mount vào `/mnt/data80g` bằng `UUID` kèm `noatime` trong `/etc/fstab`.
- [ ] PostgreSQL 16 cài từ PGDG repository, cụm `16 main` đang `online`.
- [ ] `PGDATA` nằm tại `/mnt/data80g/pgdata` (quyền `700`), `pg_wal` là symlink trỏ về `/var/lib/postgresql/wal_data` (quyền `700`).
- [ ] `vm.overcommit_memory = 2`, `vm.overcommit_ratio = 80`, `vm.swappiness = 1`.
- [ ] THP là `never` (hoặc `madvise`) và có service `disable-thp` chạy sau reboot.
- [ ] Tiến trình `postmaster` nhận đúng `Max open files = 65536` và `Max processes = 32768`.
