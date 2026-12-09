# Payment Domain

> **Dùng file này khi:** Làm việc với tính năng QR, thanh toán, polling, group payment, webhook.

---

## Tổng quan Payment Flow

```
[Session: waiting_for_payment]
  ↓
Admin/Member chọn người cần thu tiền
  ↓
┌─────────────────────┬─────────────────────────────┐
│ Single QR (1 người) │ Group QR (nhiều người/buổi) │
│ code: CL...         │ code: GR...                 │
└────────┬────────────┴──────────┬──────────────────┘
         └──────────┬────────────┘
              Trang /pay?code=X&amount=Y (PUBLIC)
                    ↓
              Hiển thị QR VietQR
                    ↓
              FE polling check_qr_status() mỗi 2s
                    ↓
         ┌──────────────────────────────┐
         │ Banking webhook detect code  │
         │ hoặc Admin confirm thủ công  │
         └──────────────────────────────┘
                    ↓
              paid_amount cập nhật
              status = 'partial' | 'paid'
                    ↓
         [Trigger check_session_completion]
         Nếu tất cả 'paid' → session.status = 'done'
```

---

## QR Generation

### VietQR URL format

```
https://img.vietqr.io/image/{BANK_ID}-{ACCOUNT_NO}-{TEMPLATE}.png
  ?amount={amount}
  &addInfo={payment_code}  ← payment_code là "nội dung chuyển khoản"
```

**Config hiện tại:** FE đọc bank từ bảng `bank_config` qua `src/composables/useBankConfig.ts`.

- `activeBank` = bản ghi `is_active=true`
- Nếu bảng rỗng hoặc query lỗi, fallback về TPBank hardcoded để không block luồng thanh toán

---

## Single Payment (code: `CL...`)

**Tạo khi:** Admin finalize session → mỗi member tự động được tạo 1 `payment_code` dạng `CL` + 6 ký tự uppercase.

**Flow:**

```
Admin bấm icon QR bên cạnh tên member
  → PaymentQRModal mở ra với code = snapshot.payment_code, amount = remaining_amount
  → FE start polling check_qr_status(code)
  → Khi success → emit('success') → reload session data
```

**Hoặc** share link: `/pay?code=CLXXXXXX&amount=150000`

---

## Group Payment (code: `GR...`)

**Dùng khi:** Một người trả cho nhiều người cùng buổi, hoặc 1 người trả nhiều buổi.

**RPC:** `create_group_payment(p_snapshot_ids: uuid[]) → { group_code, total_amount }`

**Logic chống spam (fingerprint):**

```
1. Sort snapshot_ids
2. fingerprint = md5(join(sorted_ids, ','))
3. Nếu có group_code với fingerprint này còn hạn (expires_at > now()) → REUSE (không tạo mới)
4. Nếu không → tạo code mới = 'GR' + random 6 chars
5. group_payment_requests.expires_at = now() + 1 day
```

> Khi tái sử dụng, `total_amount` được cập nhật lại theo số nợ hiện tại (đề phòng admin sửa giá).

---

## Manual Payment (Admin confirm thủ công)

**Component:** `ManualPaymentModal.vue`  
**RPC:** `add_manual_payment(p_snapshot_id, p_amount, p_note)`

**Dùng khi:** Member trả tiền mặt, hoặc chuyển khoản nhưng webhook không catch được.

```
RPC add_manual_payment:
1. INSERT INTO session_payments (snapshot_id, amount, transaction_id='CASH-{epoch}', payment_method='cash')
2. v_new_paid = current_paid + p_amount
3. UPDATE session_costs_snapshot:
   - paid_amount = v_new_paid
   - status = 'paid' nếu v_new_paid >= final_amount, else 'partial'
```

> `transaction_id` format cho cash: `CASH-{unix_timestamp}` — đảm bảo UNIQUE.

---

## Payment Polling

**Composable:** `src/composables/usePaymentPolling.ts`

```typescript
const { data, startPolling, stopPolling } = usePaymentPolling(code, intervalMs = 2000)

// data shape:
interface PollResult {
  found: boolean
  total: number    // Số tiền mục tiêu
  paid: number     // Đã trả
  success: boolean // remaining <= 1000đ
  details: PaymentMemberDetail[]
}
```

**Lifecycle:**

- `startPolling()` → gọi ngay lập tức + setInterval mỗi 2s
- Khi `data.success = true` → `stopPolling()` tự động
- `onUnmounted` → `stopPolling()` để tránh memory leak
- `PaymentQRModal` watch `isOpen` → start/stop polling theo

---

## Trigger: `check_session_completion`

**Loại:** AFTER UPDATE trigger trên `session_costs_snapshot`

```sql
-- Logic:
IF NEW.status = 'paid' THEN
  IF (còn_unpaid_count = 0 trong session này) THEN
    UPDATE sessions SET status = 'done'
    WHERE id = NEW.session_id AND status = 'waiting_for_payment'
  END IF
END IF
```

> Session tự động chuyển `done` khi **tất cả** snapshots trong session đều `paid`. Không cần admin confirm thêm.

---

## Trigger: `prevent_change_on_locked_session`

Chặn INSERT/UPDATE/DELETE trên:

- `interval_presence`
- `session_registrations`

Khi `sessions.status != 'open'`. Raise EXCEPTION nếu vi phạm.

---

## Payment View (`/pay`) — Trang Public

**URL:** `/pay?code=CLXXXXXX&amount=150000`

**Không yêu cầu login.** Member có thể share link này cho người khác.

**Features:**

- Số tiền hiển thị/encode vào QR lấy từ DB (`check_qr_status.remaining`), không tin `amount` trên URL. URL `amount` chỉ là fallback (link cũ, RPC lỗi, mã không tồn tại).
- Polling `check_qr_status` (2s) + re-check ngay khi tab quay lại từ app ngân hàng (`visibilitychange`). Khi `success` → hiện màn "Thanh toán thành công".
- QR VietQR, copy nội dung CK, nút **Lưu ảnh QR** (share sheet chỉ gửi file; fallback `<a download>`), nút Chia sẻ, khối thông tin chuyển khoản thủ công (copy STK).
- **Mở app ngân hàng (mobile):** `src/utils/bankDeeplink.ts` dựng `https://dl.vietqr.io/pay?app=..&ba=STK@mã_NH&am=..&tn=..&bn=..&url=..`. Danh sách app lấy từ `api.vietqr.io/v2/{ios|android}-app-deeplinks` (`useBankApps`).
  - Chỉ 5 app có autofill: `mb, icb, bidv, acb, ocb`. App khác chỉ mở app (nội dung CK được copy sẵn).
  - `url=` (return URL) **bắt buộc**, thiếu thì không autofill. `ba` dùng mã ngân hàng nhận tiền (`bank_config.bank_id` lowercase).
  - Rate limit phía VietQR: vài lần/phút/IP; quá thì app vẫn mở nhưng không điền. Dịch vụ bên thứ ba, có thể bị tắt → luôn giữ QR + copy làm dự phòng.
- Route `/pay` có `meta.standalone` → `App.vue` ẩn AppHeader/BottomNav (app còn lại light-only; trang này hỗ trợ dark theo hệ điều hành).

---

## RPC tổng hợp liên quan đến Payment

| RPC                    | Args                              | Mô tả                                               |
| ---------------------- | --------------------------------- | --------------------------------------------------- |
| `finalize_session`     | `p_session_id`                    | Tính tiền + tạo snapshots + set waiting_for_payment |
| `check_qr_status`      | `p_code`                          | Polling status (single/group)                       |
| `create_group_payment` | `p_snapshot_ids[]`                | Tạo/reuse group QR                                  |
| `add_manual_payment`   | `p_snapshot_id, p_amount, p_note` | Confirm trả tiền thủ công                           |

---

## Edge Cases

1. **Member trả dư:** `paid_amount > final_amount` → status = 'paid'. Số dư không được hoàn tự động.
2. **Group QR khi 1 người đã paid:** `remaining` giảm, progress bar tăng. Người còn lại vẫn có thể trả qua group QR.
3. **Webhook delay:** Polling 2s có thể miss nếu webhook chậm. FE sẽ catch ở poll tiếp theo.
4. **Group QR hết hạn (1 ngày):** `create_group_payment` gọi lại → tạo code mới (fingerprint cũ đã expire).
