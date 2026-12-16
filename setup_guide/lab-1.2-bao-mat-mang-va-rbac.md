# Hướng dẫn Cài đặt Lab 1.2: Bảo mật Tầng Mạng (`pg_hba.conf`) & Phân quyền RBAC

> **Nguồn tham chiếu:** `runbooks/golden-configuration-pg16.md` & `runbooks/kiem-chung-phan-quyen-tu-dong.md`  
> **Môi trường áp dụng:** `pg-primary` (`192.168.1.74`) — PostgreSQL 16 — Database `labdb`, Schema `app`

---

## Bước 1: Chuẩn hóa `postgresql.conf` (Lắng nghe mạng & Mã hóa mật khẩu)

### 1.1. Bản chất & Lý do
- **`listen_addresses`**: Mặc định PostgreSQL chỉ lắng nghe trên `localhost`. Để các ứng dụng/admin từ mạng nội bộ kết nối được vào `192.168.1.74`, cần mở lắng nghe mạng.
- **`password_encryption = 'scram-sha-256'`**: Bắt buộc mã hóa mật khẩu mới tạo theo chuẩn băm an toàn `SCRAM-SHA-256` (thay thế `md5` đã lỗi thời và dễ bị tấn công dò mật khẩu).

### 1.2. Các lệnh thực hiện

1. **Chỉnh sửa `/etc/postgresql/16/main/postgresql.conf`:**
   Mở file bằng `sudo nano /etc/postgresql/16/main/postgresql.conf` và đảm bảo 2 dòng sau được bật (bỏ dấu `#`):
   ```ini
   listen_addresses = '*'
   password_encryption = 'scram-sha-256'
   ```
   *(Lưu ý: thay đổi `listen_addresses` bắt buộc phải **restart** PostgreSQL mới có hiệu lực).*

2. **Khởi động lại dịch vụ và kiểm chứng:**
   ```bash
   sudo systemctl restart postgresql@16-main
   sudo -u postgres psql -c "SHOW listen_addresses;" -c "SHOW password_encryption;"
   ```

---

## Bước 2: Xây dựng Ma trận Phân quyền RBAC (Database, Schema, Group Roles & Login Users)

### 2.1. Bản chất & Lý do
- **Nguyên tắc tách biệt Group Role và Login User:** Không cấp quyền trực tiếp cho từng tài khoản đăng nhập (`app_user`, `report_user`, `deploy_user`). Thay vào đó, tạo các **Group Role** (`NOLOGIN`) đại diện cho chức năng (`app_readonly`, `app_readwrite`, `migration_deployer`), cấp quyền vào Group Role rồi gán user vào nhóm. Khi nhân sự hoặc service thay đổi, chỉ cần thu hồi/thêm thành viên mà không phải sửa lại hàng loạt quyền trên bảng.
- **Tách riêng `migration_deployer`:** Đảm bảo tài khoản ứng dụng (`app_user`) chỉ được thao tác dữ liệu (DML), không thể chạy DDL (`DROP TABLE`, `ALTER TABLE`) làm hỏng cấu trúc hệ thống khi ứng dụng bị tấn công SQL Injection.

### 2.2. Ma trận phân quyền mục tiêu

| Group Role | Login User thành viên | Database (`CONNECT`) | Schema `app` | Table | Sequence | DDL |
| --- | --- | --- | --- | --- | --- | --- |
| `app_readonly` | `report_user` | Có | `USAGE` | `SELECT` | Không | Không |
| `app_readwrite` | `app_user` | Có | `USAGE` | `SELECT, INSERT, UPDATE, DELETE` | `USAGE, SELECT` | Không |
| `migration_deployer` | `deploy_user` | Có | `USAGE, CREATE` (Owner) | Toàn quyền (Owner) | Toàn quyền (Owner) | Có (Owner) |

### 2.3. Các lệnh thực hiện

1. **Đăng nhập `psql` bằng superuser `postgres` nội bộ:**
   ```bash
   sudo -u postgres psql
   ```

2. **Tạo các Group Role (`NOLOGIN`) và Login User (`LOGIN`):**
   ```sql
   -- 1. Tạo 3 Group Roles (không cho đăng nhập trực tiếp)
   CREATE ROLE app_readonly NOLOGIN;
   CREATE ROLE app_readwrite NOLOGIN;
   CREATE ROLE migration_deployer NOLOGIN;

   -- 2. Tạo 3 Login Users (thay mật khẩu mạnh khi dùng thực tế)
   CREATE ROLE report_user LOGIN PASSWORD 'ReportStrongPass!123';
   CREATE ROLE app_user    LOGIN PASSWORD 'AppStrongPass!123';
   CREATE ROLE deploy_user LOGIN PASSWORD 'DeployStrongPass!123';

   -- 3. Gán Login Users vào Group Roles tương ứng
   GRANT app_readonly       TO report_user;
   GRANT app_readwrite      TO app_user;
   GRANT migration_deployer TO deploy_user;
   ```
   - `NOLOGIN`: Role chỉ dùng để gom nhóm quyền, không thể đăng nhập trực tiếp.
   - `LOGIN`: Tài khoản được phép đăng nhập; mặc định PostgreSQL bật `INHERIT` nên user tự động thừa hưởng quyền của Group Role.

3. **Tạo Database `labdb`, siết quyền `PUBLIC`, tạo Schema `app` và cấp quyền nền:**
   ```sql
   -- Tạo database labdb
   CREATE DATABASE labdb;

   -- Chuyển kết nối vào labdb
   \c labdb

   -- Thu hồi quyền mặc định của nhóm PUBLIC (nguyên tắc tối thiểu quyền)
   REVOKE ALL ON DATABASE labdb FROM PUBLIC;
   REVOKE CREATE ON SCHEMA public FROM PUBLIC;

   -- Cấp quyền kết nối vào labdb cho 3 Group Roles
   GRANT CONNECT ON DATABASE labdb TO app_readonly, app_readwrite, migration_deployer;

   -- Tạo schema app và giao quyền sở hữu cho migration_deployer
   CREATE SCHEMA app AUTHORIZATION migration_deployer;

   -- Cấp quyền USAGE trên schema app cho nhóm đọc và đọc/ghi
   GRANT USAGE ON SCHEMA app TO app_readonly, app_readwrite;
   ```
   - `\c labdb`: Lệnh meta của `psql` để chuyển phiên làm việc sang database `labdb`.
   - `AUTHORIZATION migration_deployer`: Gán `migration_deployer` làm chủ sở hữu (`Owner`) của schema `app`, tự động có cả `USAGE` và `CREATE`.

---

## Bước 3: Cấu hình `ALTER DEFAULT PRIVILEGES` (Auto-Grant cho bảng tạo sau)

### 3.1. Bản chất & Lý do
- Lệnh `GRANT ... ON ALL TABLES IN SCHEMA app` chỉ có tác dụng với các bảng **đã tồn tại tại thời điểm chạy lệnh**.
- Khi `migration_deployer` chạy script migration tạo bảng mới trong tương lai, ứng dụng (`app_readwrite`) và báo cáo (`app_readonly`) sẽ bị báo lỗi `permission denied` nếu không có `ALTER DEFAULT PRIVILEGES`.
- Tham số `FOR ROLE migration_deployer` cực kỳ quan trọng: nếu bỏ qua, quy tắc mặc định sẽ chỉ áp dụng cho các bảng do `postgres` tạo, chứ **không** áp dụng cho bảng do `migration_deployer` tạo!

### 3.2. Các lệnh thực hiện (đang ở trong database `labdb`)

```sql
-- Tự động cấp quyền SELECT trên bảng mới cho app_readonly
ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app
    GRANT SELECT ON TABLES TO app_readonly;

-- Tự động cấp quyền SELECT, INSERT, UPDATE, DELETE trên bảng mới cho app_readwrite
ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app_readwrite;

-- Tự động cấp quyền dùng Sequence (cho cột serial/bigserial) cho app_readwrite
ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app
    GRANT USAGE, SELECT ON SEQUENCES TO app_readwrite;
```

**Kiểm chứng cấu hình RBAC và Default Privileges:**
```sql
\du
\dn+
\ddp
\drg
```
- `\du`: Liệt kê các Role và thuộc tính.
- `\dn+`: Liệt kê Schema kèm chủ sở hữu và quyền truy cập.
- `\ddp`: Liệt kê quy tắc `Default access privileges` (phải thấy Owner là `migration_deployer`, Schema là `app`).
- `\drg`: Liệt kê quan hệ thành viên (Role Grants) giữa Login Users và Group Roles.

Thoát `psql` bằng `\q`.

---

## Bước 4: Cấu hình Bảo mật Tầng Mạng (`pg_hba.conf`)

### 4.1. Bản chất & Lý do
- **Thứ tự đánh giá (First-Match Wins):** PostgreSQL đọc `/etc/postgresql/16/main/pg_hba.conf` **từ trên xuống dưới**. Ngay khi gặp dòng đầu tiên khớp với `(Type, Database, User, Address)`, nó áp dụng `Method` của dòng đó và **bỏ qua toàn bộ các dòng phía dưới**.
- Do đó, các quy tắc **chặn (`reject`)** đối với superuser `postgres` từ xa phải đặt ở **trên cùng**.
- **Ký hiệu `+group_role`:** Khớp với tất cả các user là thành viên của group role đó (ví dụ `+app_readwrite` sẽ khớp với `app_user`).
- **Giới hạn CIDR theo phân vùng mạng:**
  - Admin/Deploy (`+migration_deployer`): Chỉ cho phép từ IP máy quản trị `192.168.1.74/32`.
  - App (`+app_readwrite`): Cho phép từ dải App `192.168.1.0/25`, chặn rõ ràng ở dải Analytics `192.168.1.128/25`.
  - Analytics (`+app_readonly`): Chỉ cho phép từ dải `192.168.1.128/25`.

### 4.2. Các lệnh thực hiện

1. **Sao lưu file gốc trước khi sửa:**
   ```bash
   sudo cp /etc/postgresql/16/main/pg_hba.conf /etc/postgresql/16/main/pg_hba.conf.bak
   ```

2. **Chỉnh sửa `/etc/postgresql/16/main/pg_hba.conf`:**
   Mở file bằng `sudo nano /etc/postgresql/16/main/pg_hba.conf`, comment lại các dòng `host` cũ và cấu hình theo đúng thứ tự chuẩn sau:
   ```text
   # TYPE  DATABASE  USER                 ADDRESS           METHOD
   # 1-2. Chặn hoàn toàn superuser postgres kết nối qua mạng (IPv4 & IPv6)
   host    all       postgres             0.0.0.0/0         reject
   host    all       postgres             ::/0              reject

   # 3. Cho phép quản trị nội bộ qua Unix domain socket bằng peer
   local   all       postgres                               peer

   # 4. Admin / Migration Deployer
   host    all       +migration_deployer  192.168.1.74/32   scram-sha-256

   # 5-6. Application (Read/Write)
   host    all       +app_readwrite       192.168.1.0/25    scram-sha-256
   host    all       +app_readwrite       192.168.1.128/25  reject

   # 7. Analytics (Read-Only)
   host    all       +app_readonly        192.168.1.128/25  scram-sha-256
   ```

3. **Reload cấu hình (không gây ngắt kết nối hiện tại):**
   ```bash
   sudo -u postgres psql -c "SELECT pg_reload_conf();"
   ```
   - `pg_reload_conf()`: Đọc lại `pg_hba.conf` trực tuyến mà không cần restart PostgreSQL.

4. **Kiểm chứng cú pháp `pg_hba.conf`:**
   ```bash
   sudo -u postgres psql -c "
   SELECT line_number, type, database, user_name, address, auth_method, error
   FROM pg_hba_file_rules
   ORDER BY line_number;"
   ```
   - Kỳ vọng: Toàn bộ 7 dòng hiển thị đúng thứ tự và cột `error` hoàn toàn trống (`NULL`).

---

## Bước 5: Kiểm chứng Toàn diện (Network Security & Auto-Grant RBAC)

### 5.1. Kiểm chứng chặn `postgres` qua mạng
```bash
psql -h 192.168.1.74 -U postgres -c "SELECT 1;"
```
- **Kỳ vọng:** Bị từ chối ngay lập tức với thông báo `pg_hba.conf rejects connection for host ... user "postgres"`.

### 5.2. Tạo bảng mới bằng `deploy_user` (đóng vai `migration_deployer`)
```bash
psql -h 192.168.1.74 -U deploy_user -d labdb -c "
SET ROLE migration_deployer;
CREATE TABLE app.demo_add_orders (
    id bigserial PRIMARY KEY,
    item text NOT NULL,
    created_at timestamptz DEFAULT now()
);"
```
- **Tại sao phải chạy `SET ROLE migration_deployer;`?** Vì `ALTER DEFAULT PRIVILEGES` được gắn cho `FOR ROLE migration_deployer`. Khi `deploy_user` chuyển vai trò sang `migration_deployer`, bảng mới tạo sẽ có chủ sở hữu là `migration_deployer` và kích hoạt cơ chế Auto-Grant.
- **Kỳ vọng:** Trả về `SET` và `CREATE TABLE`. **Không chạy thêm bất kỳ lệnh `GRANT` thủ công nào.**

### 5.3. Kiểm chứng `app_user` (`app_readwrite`)
1. **Test DML (`INSERT`, `SELECT`, `UPDATE`) + Sequence (`bigserial`):**
   ```bash
   psql -h 192.168.1.74 -U app_user -d labdb -c "
   INSERT INTO app.demo_add_orders (item) VALUES ('PostgreSQL Server');
   SELECT * FROM app.demo_add_orders;
   UPDATE app.demo_add_orders SET item = 'PostgreSQL 16 HA' WHERE id = 1;
   SELECT * FROM app.demo_add_orders;"
   ```
   - **Kỳ vọng:** `INSERT 0 1`, `UPDATE 1` và `SELECT` thành công.

2. **Test chặn DDL (`DROP TABLE`):**
   ```bash
   psql -h 192.168.1.74 -U app_user -d labdb -c "DROP TABLE app.demo_add_orders;"
   ```
   - **Kỳ vọng:** Báo lỗi `ERROR:  must be owner of table demo_add_orders`.

### 5.4. Kiểm chứng `report_user` (`app_readonly`)
*(Lưu ý: Nếu chạy trên máy `192.168.1.74`, IP này không thuộc dải `192.168.1.128/25` nên kết nối mạng của `report_user` sẽ bị `pg_hba.conf` chặn — đó là hành vi đúng. Để kiểm chứng quyền RBAC trong DB, test qua phiên local với `SET ROLE report_user`)*:
```bash
sudo -u postgres psql -d labdb -c "
SET ROLE report_user;
SELECT * FROM app.demo_add_orders;
INSERT INTO app.demo_add_orders (item) VALUES ('Unauthorized');"
```
- **Kỳ vọng:** `SELECT` trả về dữ liệu thành công; `INSERT` bị chặn với `ERROR:  permission denied for table demo_add_orders`.

### 5.5. Kiểm chứng ACL từ System Catalog (`\dp`)
```bash
sudo -u postgres psql -d labdb -c "\dp app.demo_add_orders*"
```
- **Kỳ vọng:**
  - Bảng `app.demo_add_orders`: có `app_readonly=r/migration_deployer`, `app_readwrite=arwd/migration_deployer`, `migration_deployer=arwdDxt/migration_deployer`.
  - Sequence `app.demo_add_orders_id_seq`: có `app_readwrite=rU/migration_deployer`, `migration_deployer=rwU/migration_deployer`.

---

## Checklist nghiệm thu nhanh Lab 1.2

- [ ] `password_encryption` là `scram-sha-256`.
- [ ] `pg_hba.conf` chặn hoàn toàn `postgres` qua mạng IPv4/IPv6, chỉ cho `local/peer`, không có lỗi trong `pg_hba_file_rules`.
- [ ] Tạo đủ 3 Group Roles (`app_readonly`, `app_readwrite`, `migration_deployer`) và 3 Login Users (`report_user`, `app_user`, `deploy_user`).
- [ ] Đã cấu hình `ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app`.
- [ ] Đã chứng minh được Auto-Grant hoạt động trên bảng mới tạo (`app_user` đọc/ghi được nhưng không `DROP` được; `report_user` chỉ đọc được, không ghi được).
