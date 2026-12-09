# Database Schema Reference

> **Dùng file này khi:** Viết SQL, migration, RPC, RLS policy, hoặc cần biết chính xác tên cột và kiểu dữ liệu.

**Supabase Project:** `bufpmpehugzysvmbjlub` | PostgreSQL 17  
**Schema:** `public` (tất cả tables bên dưới đều có RLS enabled)

---

## Entity Relationship Overview

```
auth.users
   └─ members (user_id FK → auth.users)
         ├─ session_registrations (member_id FK)
         ├─ interval_presence     (member_id FK)
         ├─ session_costs_snapshot(member_id FK)
         └─ session_extra_charges (member_id FK)

sessions
   ├─ session_intervals     (session_id FK)
   │     └─ interval_presence (interval_id FK)
   ├─ session_registrations  (session_id FK)
   ├─ session_extra_charges  (session_id FK)
   ├─ session_costs_snapshot (session_id FK)
   │     └─ session_payments  (snapshot_id FK)
   └─ session_court_bookings (session_id FK) — per-court pricing

group_payment_requests
   └─ snapshot_ids: uuid[]  ← array ref tới session_costs_snapshot (KHÔNG có FK)
```

---

## Tables

### `members`

Danh sách thành viên CLB. Liên kết với `auth.users` qua `user_id`.

| Column         | Type        | Nullable | Default            | Ghi chú                  |
| -------------- | ----------- | -------- | ------------------ | ------------------------ |
| `id`           | uuid        | NO       | uuid_generate_v4() | PK                       |
| `user_id`      | uuid        | YES      |                    | FK → auth.users.id       |
| `display_name` | text        | NO       |                    | Tên hiển thị             |
| `role`         | user_role   | YES      | 'member'           | Enum: admin / member     |
| `is_active`    | boolean     | YES      | true               | Có đang hoạt động không  |
| `created_at`   | timestamptz | YES      | now()              |                          |
| `updated_at`   | timestamptz | YES      | now()              |                          |

---

### `sessions`

Mỗi row là 1 buổi đánh cầu lông.

| Column                | Type           | Nullable | Default            | Ghi chú                         |
| --------------------- | -------------- | -------- | ------------------ | ------------------------------- |
| `id`                  | uuid           | NO       | uuid_generate_v4() | PK                              |
| `title`               | text           | NO       |                    | Tên buổi (VD: "Thứ 3 - 07/01")  |
| `start_time`          | timestamptz    | NO       |                    | Giờ bắt đầu                     |
| `end_time`            | timestamptz    | NO       |                    | Giờ kết thúc                    |
| `price_per_hour`      | numeric        | YES      | 0                  | Giá sân mỗi giờ (VND)           |
| `default_court_count` | integer        | YES      | 1                  | Số sân mặc định                 |
| `court_fee_addon`     | numeric        | YES      | 0                  | Phụ phí sân cố định (cộng thêm theo weighted intervals) |
| `shuttle_fee_total`   | numeric        | YES      | 0                  | Tổng tiền cầu cho buổi          |
| `status`              | session_status | YES      | 'open'             | Enum — xem §Enums               |
| `created_by`          | uuid           | YES      |                    | FK → auth.users.id              |
| `created_at`          | timestamptz    | YES      | now()              |                                 |
| `updated_at`          | timestamptz    | YES      | now()              |                                 |
| `deleted_at`          | timestamptz    | YES      |                    | Soft-delete timestamp cho session đã hủy |
| `shuttle_usage`       | jsonb          | NO       | '[]'               | Snapshot loại cầu đã dùng [{type_id, name, tube_price, per_tube, used}] |

---

### `session_intervals`

Mỗi row là 1 khung thời gian (~30 phút) trong buổi. Được tạo tự động khi tạo session.

| Column               | Type        | Nullable | Default            | Ghi chú                              |
| -------------------- | ----------- | -------- | ------------------ | ------------------------------------ |
| `id`                 | uuid        | NO       | uuid_generate_v4() | PK                                   |
| `session_id`         | uuid        | YES      |                    | FK → sessions.id                     |
| `start_time`         | timestamptz | NO       |                    |                                      |
| `end_time`           | timestamptz | NO       |                    |                                      |
| `idx`                | integer     | NO       |                    | Thứ tự interval trong buổi (0-based) |
| `active_court_count` | integer     | YES      | 1                  | Số sân đang dùng trong khung này     |
| `court_cost`         | numeric     | NO       | 0                  | Tổng tiền sân trong khung này (per-booking pricing) |
| `created_at`         | timestamptz | YES      | now()              |                                      |

---

### `interval_presence`

Điểm danh: ai có mặt trong từng interval.

| Column        | Type        | Nullable | Default            | Ghi chú                   |
| ------------- | ----------- | -------- | ------------------ | ------------------------- |
| `id`          | uuid        | NO       | uuid_generate_v4() | PK                        |
| `interval_id` | uuid        | YES      |                    | FK → session_intervals.id |
| `member_id`   | uuid        | YES      |                    | FK → members.id           |
| `is_present`  | boolean     | YES      | true               | true = có mặt             |
| `created_at`  | timestamptz | YES      | now()              |                           |

---

### `session_registrations`

Danh sách member đăng ký tham gia buổi.

| Column       | Type        | Nullable | Default            | Ghi chú          |
| ------------ | ----------- | -------- | ------------------ | ---------------- |
| `id`         | uuid        | NO       | uuid_generate_v4() | PK               |
| `session_id` | uuid        | YES      |                    | FK → sessions.id |
| `member_id`  | uuid        | YES      |                    | FK → members.id  |
| `created_at` | timestamptz | YES      | now()              |                  |

> `is_registered_not_attended` đã được remove. Trạng thái có mặt/vắng hiện chỉ dựa trên `interval_presence.is_present`.

---

### `session_extra_charges`

Phụ phí riêng cho từng thành viên trong buổi (VD: mua cầu riêng, phí khác).

| Column       | Type        | Nullable | Default            | Ghi chú               |
| ------------ | ----------- | -------- | ------------------ | --------------------- |
| `id`         | uuid        | NO       | uuid_generate_v4() | PK                    |
| `session_id` | uuid        | YES      |                    | FK → sessions.id      |
| `member_id`  | uuid        | YES      |                    | FK → members.id       |
| `amount`     | numeric     | NO       |                    | Số tiền phụ phí (VND) |
| `note`       | text        | YES      |                    | Ghi chú lý do         |
| `created_at` | timestamptz | YES      | now()              |                       |

---

### `session_costs_snapshot`

Kết quả tính tiền đã được "lock". Mỗi row = chi phí của 1 member trong 1 buổi.

| Column               | Type        | Nullable | Default            | Ghi chú                                            |
| -------------------- | ----------- | -------- | ------------------ | -------------------------------------------------- |
| `id`                 | uuid        | NO       | uuid_generate_v4() | PK                                                 |
| `session_id`         | uuid        | YES      |                    | FK → sessions.id                                   |
| `member_id`          | uuid        | YES      |                    | FK → members.id                                    |
| `final_amount`       | numeric     | NO       |                    | Tổng tiền phải trả (đã làm tròn 1k)                |
| `court_fee_amount`   | numeric     | YES      | 0                  | Phần tiền sân                                      |
| `shuttle_fee_amount` | numeric     | YES      | 0                  | Phần tiền cầu                                      |
| `extra_fee_amount`   | numeric     | YES      | 0                  | Phần phụ phí                                       |
| `paid_amount`        | numeric     | YES      | 0                  | Đã trả bao nhiêu                                   |
| `payment_code`       | text        | YES      |                    | UNIQUE. Prefix: CL... (single)                     |
| `status`             | payment_status | YES   | 'pending'          | Enum: pending/partial/paid |
| `created_at`         | timestamptz | YES      | now()              |                                                    |

**Derived:**

- `remaining = final_amount - paid_amount`

---

### `session_payments`

Log từng lần thanh toán thực tế (mỗi transaction = 1 row).

| Column           | Type        | Nullable | Default            | Ghi chú                        |
| ---------------- | ----------- | -------- | ------------------ | ------------------------------ |
| `id`             | uuid        | NO       | uuid_generate_v4() | PK                             |
| `snapshot_id`    | uuid        | YES      |                    | FK → session_costs_snapshot.id |
| `amount`         | numeric     | NO       |                    | Số tiền của transaction này    |
| `transaction_id` | text        | YES      |                    | UNIQUE. ID từ ngân hàng        |
| `raw_content`    | text        | YES      |                    | Raw data từ webhook ngân hàng  |
| `payment_method` | text        | YES      | 'transfer'         | Phương thức thanh toán         |
| `note`           | text        | YES      |                    | Ghi chú cho manual payment     |
| `created_at`     | timestamptz | YES      | now()              |                                |

---

### `group_payment_requests`

QR group — gom nhiều snapshot thành 1 mã thanh toán.

| Column         | Type        | Nullable | Default            | Ghi chú                                   |
| -------------- | ----------- | -------- | ------------------ | ----------------------------------------- |
| `id`           | uuid        | NO       | uuid_generate_v4() | PK                                        |
| `group_code`   | text        | NO       |                    | UNIQUE. Prefix: GR...                     |
| `snapshot_ids` | uuid[]      | NO       |                    | **⚠️ Không có FK** — array of snapshot IDs |
| `total_amount` | numeric     | NO       |                    | Tổng tiền lúc tạo QR                      |
| `fingerprint`  | text        | YES      |                    | Hash để detect duplicate                  |
| `expires_at`   | timestamptz | YES      | now()+1day         | Thời hạn QR                               |
| `created_at`   | timestamptz | YES      | now()              |                                           |

---

### `bank_config`

Config ngân hàng cho VietQR. FE đọc từ bảng này qua composable `useBankConfig()` và dùng fallback cứng khi cần.

| Column           | Type    | Nullable | Ghi chú             |
| ---------------- | ------- | -------- | ------------------- |
| `id`             | uuid    | NO       | PK                  |
| `bank_id`        | text    | NO       | Mã ngân hàng VietQR |
| `account_number` | text    | NO       |                     |
| `account_name`   | text    | NO       |                     |
| `template`       | text    | YES      | VietQR template     |
| `is_active`      | boolean | YES      |                     |

---

### `session_court_bookings`

Lịch thuê sân cụ thể, mỗi row là một khung giờ của một sân. Lưu giá theo giờ (`price_per_hour`) để tính tiền sân theo từng sân thay vì một giá chung.

| Column            | Type        | Ghi chú                              |
| ----------------- | ----------- | ------------------------------------ |
| `id`              | uuid        | PK                                   |
| `session_id`      | uuid        | FK → sessions.id                     |
| `court_name`      | text NOT NULL | Tên sân, CHECK `court_name ~ '\S'` |
| `start_time`      | timestamptz | CHECK `end_time > start_time`        |
| `end_time`        | timestamptz |                                      |
| `price_per_hour`  | numeric     | NOT NULL DEFAULT 0                   |

### `app_settings`

Key/value cài đặt toàn app (hiện chỉ `app_timezone`, mặc định `Asia/Ho_Chi_Minh`). RLS bật, **không policy, không grant**: chỉ đọc/ghi qua `get_app_settings()` (anon + authenticated) và `set_app_setting(key, value)` (admin, key nằm trong whitelist, múi giờ phải có trong `pg_timezone_names`).

### `shuttle_types`

Danh mục loại cầu. Admin quản lý ở Settings.

| Column        | Type    | Ghi chú                |
| ------------- | ------- | ---------------------- |
| `id`          | uuid    | PK                     |
| `name`        | text    | Tên loại cầu           |
| `tube_price`  | numeric | Giá một ống (VND)     |
| `per_tube`    | integer | Số quả mỗi ống         |
| `is_active`   | boolean | DEFAULT true           |

---

## Enums (Postgres TYPE)

```sql
-- session_status
CREATE TYPE session_status AS ENUM ('open', 'waiting_for_payment', 'done', 'cancelled');

-- user_role  
CREATE TYPE user_role AS ENUM ('admin', 'member');

-- payment_status
CREATE TYPE payment_status AS ENUM ('pending', 'partial', 'paid');
```

---

## Views

### `view_session_summary`

Tổng hợp số liệu cho từng session (dùng ở Dashboard).

**Computed columns:**

- `total_court_cost` — tính từ booking cost (ưu tiên `court_cost` per-interval nếu > 0, else `active_court_count × price_per_hour/2`) + `court_fee_addon`
- `total_extra_cost` — SUM từ `session_extra_charges`
- `total_registrations` — COUNT từ `session_registrations`
- `total_collected` — SUM paid_amount từ `session_costs_snapshot`

> Các views summary/debt/details đều lọc `sessions.deleted_at IS NULL` để ẩn session đã soft-delete.

### `view_member_session_details`

Chi tiết từng buổi nợ của 1 member. Dùng ở trang Member Detail.

**Columns chính:** `snapshot_id, member_id, session_id, session_title, start_time, final_amount, paid_amount, remaining_amount, status, payment_code`

## RPC layer (client không đọc/ghi bảng trực tiếp)

App chỉ gọi RPC (`supabase.rpc`); `src/__tests__/dataAccess.gate.test.ts` fail nếu có `supabase.from(...)` ngoài test, hoặc RPC được gọi mà không có trong `docs/sql-export/06_functions.sql`. Đọc: `list_members`, `get_member`, `get_my_profile`, `get_member_detail`, `list_member_debts`, `get_member_debt`, `list_unpaid_snapshots`, `get_snapshots_payment_status`, `list_bank_configs`, `list_shuttle_types`, `get_app_settings`, `list_session_extra_charges`, `get_session_detail`, `get_session_costs`, `list_session_snapshots`. Ghi (admin): `add_member`, `update_member`, `delete_member`, `add_bank_config`, `set_active_bank_config`, `delete_bank_config`, `upsert_shuttle_type`, `reorder_shuttle_types`, `set_app_setting`, `add_session_extra_charge`, `delete_session_extra_charge`, `set_member_presence`, `cancel_session`, `add_cash_payment_for_member`. `create_group_payment` vẫn cho anon (khách tự thanh toán).

**Chi phí live chỉ admin xem:** `get_session_detail` trả mọi trường tiền = 0 và `costs_hidden = true`, `get_session_costs` trả rỗng, `list_session_extra_charges` trả rỗng — khi người gọi không phải admin và buổi còn `open`. Việc *cưỡng chế* ở DB chỉ trọn vẹn sau phase lockdown (thu hồi SELECT trực tiếp lên bảng/view cost và EXECUTE `calculate_session_costs` của anon).
