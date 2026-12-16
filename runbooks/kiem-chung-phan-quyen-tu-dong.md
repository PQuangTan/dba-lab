# Bằng chứng kiểm chứng Auto-Grant RBAC (`ALTER DEFAULT PRIVILEGES`)

**Phạm vi:** Tiêu chí nghiệm thu (add #2) — Giai đoạn 1 (Lab 1.2)  
**Người thực hiện:** `Phan Quang Tấn`  
**Ngày thực hiện:** `2026-12-16`  
**Môi trường:** `pg-primary` (`192.168.1.74`) — PostgreSQL 16 — Database `labdb`, Schema `app`  
**Tài liệu liên quan:** `golden-configuration-pg16.md`

---

## 1. Mục tiêu kiểm chứng

Chứng minh rằng sau khi cấu hình `ALTER DEFAULT PRIVILEGES FOR ROLE migration_deployer IN SCHEMA app`, bất kỳ bảng và sequence mới nào do `migration_deployer` tạo ra sẽ **tự động được cấp quyền** cho:
- `app_readwrite` (`app_user`): `SELECT`, `INSERT`, `UPDATE`, `DELETE` trên bảng và `USAGE`, `SELECT` trên sequence; **không** có quyền DDL (`DROP`).
- `app_readonly` (`report_user`): chỉ `SELECT` trên bảng; **bị chặn** `INSERT`, `UPDATE`, `DELETE`.

**Điều kiện bắt buộc:** Không chạy thêm bất kỳ lệnh `GRANT` thủ công nào sau khi tạo bảng mới.

---

## 2. Bước 1 — Hiện trạng Default Privileges & Role Membership trước khi tạo bảng

**Lệnh thực thi:**
```bash
sudo -u postgres psql -d labdb -c "\ddp" -c "\drg"
```

**Kết quả thực tế:**
```text
labdb=# \ddp
                           Default access privileges
       Owner        | Schema |   Type   |          Access privileges
--------------------+--------+----------+--------------------------------------
 migration_deployer | app    | sequence | app_readwrite=rU/migration_deployer
 migration_deployer | app    | table    | app_readonly=r/migration_deployer   +
                    |        |          | app_readwrite=awd/migration_deployer
(2 rows)

-- labdb=# \drg
                    List of role grants
  Role name  |     Member of      |   Options    | Grantor
-------------+--------------------+--------------+----------
 app_user    | app_readwrite      | INHERIT, SET | postgres
 deploy_user | migration_deployer | INHERIT, SET | postgres
 report_user | app_readonly       | INHERIT, SET | postgres
(3 rows)
```

---

## 3. Bước 2 — Tạo bảng mới bằng `deploy_user` (đóng vai `migration_deployer`)

**Lệnh thực thi:**
```bash
psql -h 192.168.1.74 -U deploy_user -d labdb -c "
SET ROLE migration_deployer;
CREATE TABLE app.demo_add_orders (
    id bigserial PRIMARY KEY,
    item text NOT NULL,
    created_at timestamptz DEFAULT now()
);"
```

**Kết quả thực tế:**
```text
SET
CREATE TABLE
```

---

## 4. Bước 3 — Kiểm chứng quyền `app_user` (`app_readwrite`) — KHÔNG chạy `GRANT`

### 4.1. Test DML (`INSERT`, `SELECT`, `UPDATE`) + `SEQUENCE` (`bigserial`)
**Lệnh thực thi:**
```bash
psql -h 192.168.1.74 -U app_user -d labdb -c "
INSERT INTO app.demo_add_orders (item) VALUES ('PostgreSQL Server');
SELECT * FROM app.demo_add_orders;
UPDATE app.demo_add_orders SET item = 'PostgreSQL 16 HA' WHERE id = 1;
SELECT * FROM app.demo_add_orders;"
```

**Kết quả thực tế:**
```text
INSERT 0 1
 id |    item    |          created_at
----+------------+-------------------------------
  1 | PostgreSQL | 2026-12-16 07:10:19.696999+00
(1 row)

UPDATE 1
 id |       item       |          created_at
----+------------------+-------------------------------
  1 | PostgreSQL 16 HA | 2026-12-16 07:10:19.696999+00
(1 row)
```

### 4.2. Test chặn DDL (`DROP TABLE`)
**Lệnh thực thi:**
```bash
psql -h 192.168.1.74 -U app_user -d labdb -c "DROP TABLE app.demo_add_orders;"
```

**Kết quả thực tế:**
```text
ERROR:  must be owner of table demo_add_orders
```

---

## 5. Bước 4 — Kiểm chứng quyền `report_user` (`app_readonly`)

**Lệnh thực thi:**
```bash
sudo -u postgres psql -d labdb -c "
SET ROLE report_user;
SELECT * FROM app.demo_add_orders;
INSERT INTO app.demo_add_orders (item) VALUES ('Unauthorized');"
```

**Kết quả thực tế (kỳ vọng: `SELECT` thành công, `INSERT` báo `ERROR: permission denied for table demo_add_orders`):**
```text
SET
 id |       item       |          created_at
----+------------------+-------------------------------
  5 | PostgreSQL 16 HA | 2026-12-16 07:10:19.696999+00
(1 row)

ERROR:  permission denied for table demo_add_orders
```

---

## 6. Bước 5 — Kiểm chứng ACL từ System Catalog (`\dp`)

**Lệnh thực thi:**
```bash
sudo -u postgres psql -d labdb -c "\dp app.demo_add_orders*"
```

**Kết quả thực tế:**
```text
                                                     Access privileges
 Schema |          Name          |   Type   |               Access privileges               | Column privileges | Policies
--------+------------------------+----------+-----------------------------------------------+-------------------+----------
 app    | demo_add_orders        | table    | app_readonly=r/migration_deployer            +|                   |
        |                        |          | app_readwrite=arwd/migration_deployer        +|                   |
        |                        |          | migration_deployer=arwdDxt/migration_deployer |                   |
 app    | demo_add_orders_id_seq | sequence | app_readwrite=rU/migration_deployer          +|                   |
        |                        |          | migration_deployer=rwU/migration_deployer     |                   |
(2 rows)
```

---

## 7. Tổng hợp kết quả nghiệm thu

| Test Case | Role / User | Hành động | Kỳ vọng | Thực tế | Trạng thái |
| --- | --- | --- | --- | --- | :---: |
| TC-01 | `deploy_user` → `migration_deployer` | `CREATE TABLE app.demo_add_orders` | Thành công (Owner = `migration_deployer`) | `CREATE TABLE` thành công; `\dp` xác nhận chủ là `migration_deployer` |  |
| TC-02 | `app_user` (`app_readwrite`) | `INSERT` + `SELECT` + `UPDATE` (không `GRANT` tay) | Thành công (tự động có quyền bảng & sequence) | `INSERT 0 1` thành công; `UPDATE 1` thành công, không cần cấp quyền `GRANT` tay |  |
| TC-03 | `app_user` (`app_readwrite`) | `DROP TABLE app.demo_add_orders` | Bị từ chối (`must be owner`) | Bị chặn bởi thông báo: `ERROR:  must be owner of table demo_add_orders` |  |
| TC-04 | `report_user` (`app_readonly`) | `SELECT` trên bảng mới | Thành công | `SELECT` thành công; | ⏳ |
| TC-05 | `report_user` (`app_readonly`) | `INSERT` trên bảng mới | Bị từ chối (`permission denied`) | `INSERT` Bị chặn với thông báo `ERROR: permission denied for table demo_add_orders` | ⏳ |
| TC-06 | System Catalog (`\dp`) | Kiểm tra ACL bảng & sequence | Khớp đủ `app_readonly=r`, `app_readwrite=awd`, sequence `rU` | `\dp` hiển thị `app_readonly=r, app_readwrite=arwd`, sequence `app_readwrite=rU` | ⏳ |

**Kết luận:** *(Ghi nhận Đạt / Chưa đạt sau khi điền đủ kết quả thực tế)*
