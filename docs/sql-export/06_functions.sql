CREATE OR REPLACE FUNCTION public.add_manual_payment(p_snapshot_id uuid, p_amount numeric, p_note text DEFAULT 'Tiền mặt'::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_final_amount NUMERIC;
    v_current_paid NUMERIC;
    v_new_paid NUMERIC;
BEGIN
    -- Function runs as its owner, so it must check the caller itself.
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    IF p_snapshot_id IS NULL THEN
        RAISE EXCEPTION 'p_snapshot_id is required';
    END IF;

    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'p_amount must be > 0';
    END IF;

    -- 1. Lấy thông tin hiện tại của khoản nợ
    SELECT final_amount, paid_amount
    INTO v_final_amount, v_current_paid
    FROM session_costs_snapshot
    WHERE id = p_snapshot_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Snapshot not found: %', p_snapshot_id;
    END IF;

    -- Overpay guard: a cash payment can never exceed what is still owed.
    IF p_amount > v_final_amount - COALESCE(v_current_paid, 0) THEN
        RAISE EXCEPTION 'Số tiền vượt quá số còn nợ (%)', v_final_amount - COALESCE(v_current_paid, 0);
    END IF;

    -- 2. Insert vào bảng Payments
    INSERT INTO session_payments (
        snapshot_id,
        amount,
        transaction_id,
        raw_content,
        payment_method,
        note
    )
    VALUES (
        p_snapshot_id,
        p_amount,
        'CASH-' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSMS') || '-' || substr(md5(random()::text), 1, 6),
        p_note,
        'cash',
        p_note
    );

    -- 3. Cập nhật lại Snapshot
    v_new_paid := COALESCE(v_current_paid, 0) + p_amount;

    UPDATE session_costs_snapshot
    SET
        paid_amount = v_new_paid,
        status = CASE
            WHEN v_new_paid >= v_final_amount THEN 'paid'::public.payment_status
            ELSE 'partial'::public.payment_status
        END
    WHERE id = p_snapshot_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.add_member_to_session_full_presence(p_session_id uuid, p_member_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
BEGIN
    -- Function runs as its owner, so it must check the caller itself.
    -- Hàm này ghi session_registrations và interval_presence -- số dòng của
    -- interval_presence chính là mẫu số chia tiền, nên một thành viên đã
    -- đăng nhập nhưng không phải admin gọi được nó là kéo được hóa đơn của
    -- mọi người khác xuống.
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    -- 1. Đăng ký thành viên vào Session
    -- Cột is_registered_not_attended đã bị loại bỏ, chỉ cần đảm bảo có registration row.
    INSERT INTO session_registrations (session_id, member_id)
    VALUES (p_session_id, p_member_id)
    ON CONFLICT (session_id, member_id) 
    DO NOTHING;

    -- 2. Tick điểm danh (Present = True) cho TẤT CẢ interval của session này
    INSERT INTO interval_presence (interval_id, member_id, is_present)
    SELECT i.id, p_member_id, true
    FROM session_intervals i
    WHERE i.session_id = p_session_id
    ON CONFLICT (interval_id, member_id)
    DO UPDATE SET is_present = true;

END;
$function$;

CREATE OR REPLACE FUNCTION public.search_sessions_list(
    p_query text DEFAULT NULL,
    p_status text[] DEFAULT NULL,
    p_start_date date DEFAULT NULL,
    p_end_date date DEFAULT NULL,
    p_limit integer DEFAULT 18,
    p_cursor_status_rank integer DEFAULT NULL,
    p_cursor_session_date date DEFAULT NULL,
    p_cursor_id uuid DEFAULT NULL
)
 RETURNS TABLE(
    id uuid,
    title text,
    start_time timestamptz,
    end_time timestamptz,
    session_date date,
    status public.session_status,
    price_per_hour numeric,
    total_court_cost numeric,
    shuttle_fee_total numeric,
    total_extra_cost numeric,
    total_registrations bigint,
    total_intervals bigint,
    total_collected numeric,
    status_rank integer
 )
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_query text := nullif(trim(p_query), '');
    v_limit integer := greatest(1, least(coalesce(p_limit, 18), 100));
    v_similarity_threshold real := 0.2;
BEGIN
    RETURN QUERY
    WITH base AS (
        SELECT
            vss.*,
            CASE vss.status
                WHEN 'open'::public.session_status THEN 0
                WHEN 'waiting_for_payment'::public.session_status THEN 1
                WHEN 'done'::public.session_status THEN 2
                WHEN 'cancelled'::public.session_status THEN 3
            END AS rank_value
        FROM public.view_session_summary vss
        WHERE (p_status IS NULL OR COALESCE(array_length(p_status, 1), 0) = 0 OR vss.status::text = ANY (p_status))
          AND (p_start_date IS NULL OR vss.session_date >= p_start_date)
          AND (p_end_date IS NULL OR vss.session_date <= p_end_date)
          AND (
              v_query IS NULL
              OR lower(vss.title) LIKE '%' || lower(v_query) || '%'
              OR similarity(lower(vss.title), lower(v_query)) >= v_similarity_threshold
          )
    ),
    paged AS (
        SELECT *
        FROM base b
        WHERE (
            p_cursor_status_rank IS NULL
            OR b.rank_value > p_cursor_status_rank
            OR (b.rank_value = p_cursor_status_rank AND b.session_date < p_cursor_session_date)
            OR (b.rank_value = p_cursor_status_rank AND b.session_date = p_cursor_session_date AND b.id < p_cursor_id)
        )
        ORDER BY b.rank_value ASC, b.session_date DESC, b.id DESC
        LIMIT v_limit
    )
    SELECT
        p.id,
        p.title,
        p.start_time,
        p.end_time,
        p.session_date,
        p.status,
        p.price_per_hour,
        p.total_court_cost,
        p.shuttle_fee_total,
        p.total_extra_cost,
        p.total_registrations,
        p.total_intervals,
        p.total_collected,
        p.rank_value AS status_rank
    FROM paged p
    ORDER BY p.rank_value ASC, p.session_date DESC, p.id DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.batch_add_members_to_session(p_session_id uuid, p_member_ids uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
BEGIN
    -- Function runs as its owner, so it must check the caller itself.
    -- Hàm này ghi session_registrations và interval_presence -- số dòng của
    -- interval_presence chính là mẫu số chia tiền, nên một thành viên đã
    -- đăng nhập nhưng không phải admin gọi được nó là kéo được hóa đơn của
    -- mọi người khác xuống.
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    -- 1. Batch Insert vào bảng Registration
    -- Dùng hàm unnest() để "bung" mảng ra thành các dòng dữ liệu
    INSERT INTO session_registrations (session_id, member_id)
    SELECT p_session_id, m_id
    FROM unnest(p_member_ids) AS m_id
    ON CONFLICT (session_id, member_id) 
    DO NOTHING;

    -- 2. Batch Insert vào bảng Presence (Matrix bùng nổ)
    -- Tạo tổ hợp (Cross Join) giữa: Tất cả Intervals của Session x Tất cả Member vừa thêm
    INSERT INTO interval_presence (interval_id, member_id, is_present)
    SELECT i.id, m_id, true
    FROM session_intervals i
    CROSS JOIN unnest(p_member_ids) AS m_id
    WHERE i.session_id = p_session_id
    ON CONFLICT (interval_id, member_id)
    DO UPDATE SET is_present = true;

END;
$function$;

CREATE OR REPLACE FUNCTION public.calculate_session_costs(p_session_id uuid)
 RETURNS TABLE(member_id uuid, display_name text, final_total numeric, total_court_fee numeric, total_shuttle_fee numeric, total_extra_fee numeric, intervals_count integer)
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_court_fee_addon      NUMERIC;
    v_price_per_hour       NUMERIC;
    v_total_shuttle_fee    NUMERIC;
    v_total_court_units    INT := 0;
    v_total_intervals      INT := 0;  -- fallback denominator when court bookings don't overlap
    v_ghost_count          INT;
    v_has_priced_booking   BOOLEAN;   -- buổi này dùng giá theo sân hay công thức giờ cũ
    v_registered_count     INT;       -- mẫu số tiền sân của interval không có ai điểm danh
    v_present_court_units  INT := 0;  -- đơn vị sân của RIÊNG những interval có người
    v_present_intervals    INT := 0;  -- số interval có người (fallback của tiền cầu)
BEGIN
    -- 1. Load session config
    SELECT s.court_fee_addon, s.price_per_hour, s.shuttle_fee_total
    INTO v_court_fee_addon, v_price_per_hour, v_total_shuttle_fee
    FROM sessions s
    WHERE s.id = p_session_id;

    -- 1b. Mô hình giá được chốt MỘT LẦN cho cả buổi, không chọn lại theo
    -- từng interval. Chỉ cần một booking có giá là buổi này tính theo giá
    -- sân thật; những khung không có giá (price_per_hour = 0) khi đó đóng
    -- góp đúng 0 đồng, chứ không âm thầm rơi về công thức giờ cũ và bịa ra
    -- tiền cho một khung mà thực tế không tốn gì.
    SELECT EXISTS (
        SELECT 1 FROM session_court_bookings b
        WHERE b.session_id = p_session_id AND b.price_per_hour > 0
    ) INTO v_has_priced_booking;

    -- 2. Total court-units (SUM of active_court_count across all intervals)
    SELECT COALESCE(SUM(si.active_court_count), 0),
           COUNT(si.id)
    INTO v_total_court_units, v_total_intervals
    FROM session_intervals si
    WHERE si.session_id = p_session_id;

    -- 3. Count ghost members
    WITH member_presence_counts AS (
        SELECT r.member_id, COUNT(p.id) FILTER (WHERE p.is_present = true) AS presence_count
        FROM session_registrations r
        JOIN session_intervals i ON i.session_id = r.session_id
        LEFT JOIN interval_presence p ON p.interval_id = i.id AND p.member_id = r.member_id
        WHERE r.session_id = p_session_id
        GROUP BY r.member_id
    )
    SELECT COUNT(*) INTO v_ghost_count
    FROM member_presence_counts
    WHERE presence_count = 0;

    -- 3b. Mẫu số của một interval mà KHÔNG AI điểm danh. Sân đã đặt là tốn
    -- tiền dù không ai bước vào, và người đặt là người nợ -- nên khung đó
    -- chia đều cho MỌI người đã đăng ký buổi, đúng lý do đang bắt ghost trả
    -- tiền sân. Trước đây khung đó trả về 0 và toàn bộ tiền sân của nó không
    -- vào hóa đơn của ai.
    SELECT COUNT(*) INTO v_registered_count
    FROM session_registrations r
    WHERE r.session_id = p_session_id;

    -- 3c. Mẫu số của tiền cầu. Tiền cầu chỉ chia cho người CÓ MẶT -- ghost
    -- không trả tiền cầu, luật này đã chốt -- nên trọng số của nó phải chạy
    -- trên RIÊNG những interval có người. Chia cho v_total_court_units
    -- (tính trên MỌI interval) khiến phần tiền cầu của một khung không ai
    -- có mặt không có ai nhận: nó rơi ra ngoài mọi hóa đơn, không lỗi,
    -- không cảnh báo, và danh sách buổi cũng không hiện ra được. Cả buổi
    -- không ai điểm danh thì cả hai biến này bằng 0 và tiền cầu không có
    -- chỗ nào hợp lệ để đi -- đó đúng là lúc finalize_session phải từ chối.
    SELECT COALESCE(SUM(si.active_court_count), 0), COUNT(*)
    INTO v_present_court_units, v_present_intervals
    FROM session_intervals si
    WHERE si.session_id = p_session_id
      AND EXISTS (
          SELECT 1 FROM interval_presence p
          JOIN session_registrations r
            ON r.member_id = p.member_id AND r.session_id = p_session_id
          WHERE p.interval_id = si.id AND p.is_present = true
      );

    -- 4. Compute costs
    RETURN QUERY
    WITH
    ghost_members AS (
        SELECT r.member_id
        FROM session_registrations r
        JOIN session_intervals i ON i.session_id = r.session_id
        LEFT JOIN interval_presence p ON p.interval_id = i.id AND p.member_id = r.member_id
        WHERE r.session_id = p_session_id
        GROUP BY r.member_id
        HAVING COUNT(p.id) FILTER (WHERE p.is_present = true) = 0
    ),

    -- Mẫu số phải đếm ĐÚNG nhóm người mà tử số chia tiền cho. Truy vấn ở
    -- dưới join session_registrations, nên chỉ người ĐÃ đăng ký mới có mặt
    -- trong hóa đơn; nhưng real_present_count trước đây đếm MỌI dòng
    -- interval_presence. Một dòng điểm danh của người chưa đăng ký vì thế
    -- làm phình mẫu số mà không thêm ai vào tử số: suất tiền sân và tiền
    -- cầu của người đó không tới hóa đơn nào -- không lỗi, không cảnh báo,
    -- tiền biến mất. Trigger check_presence_member_registered chặn dòng
    -- MỚI; điều kiện dưới đây là thứ giữ cho các dòng CŨ không ăn tiền.
    interval_stats AS (
        SELECT
            i.id AS interval_id,
            i.active_court_count,
            i.court_cost,
            COUNT(p.member_id) FILTER (WHERE p.is_present = true) AS real_present_count
        FROM session_intervals i
        LEFT JOIN interval_presence p ON p.interval_id = i.id
            AND EXISTS (SELECT 1 FROM session_registrations r
                        WHERE r.session_id = p_session_id AND r.member_id = p.member_id)
        WHERE i.session_id = p_session_id
        GROUP BY i.id, i.active_court_count, i.court_cost
    ),

    member_interval_costs AS (
        SELECT
            m.id AS mem_id,
            m.display_name,

            -- A. COURT FEE — Option C additive (booking cost + addon)
            -- Ai trả khung này: người có mặt + ghost. Nhưng một interval mà
            -- KHÔNG AI điểm danh thì trước đây cả biểu thức trả 0 và tiền
            -- sân của khung đó biến mất khỏi mọi hóa đơn -- trong khi danh
            -- sách buổi vẫn cộng đủ, nên hai con số trên cùng một màn hình
            -- admin lệch nhau mà không có gì đối chiếu. Nay khung đó chia
            -- đều cho mọi người đã đăng ký (v_registered_count). Ghost nằm
            -- trong số đó nên vẫn chỉ chịu ĐÚNG MỘT suất của khung, không
            -- bị tính hai lần.
            CASE
                WHEN gm.member_id IS NOT NULL OR p.is_present = true
                     OR ist.real_present_count = 0 THEN
                    (
                            CASE
                                WHEN v_total_court_units > 0 THEN
                                    -- Normal: both booking cost and addon weighted by court-units.
                                    -- booking_cost prefers the real per-booking price when the
                                    -- session has one; sessions created before per-court pricing
                                    -- have court_cost = 0 and fall back to the old formula.
                                    -- Nhánh được chọn theo cờ của cả buổi (v_has_priced_booking),
                                    -- không theo từng interval: buổi có giá sân thì MỌI interval
                                    -- dùng court_cost (kể cả interval bằng 0 -- đúng là không tốn
                                    -- tiền); buổi không có giá sân nào thì MỌI interval dùng công
                                    -- thức giờ cũ. Trộn hai mô hình trong cùng một buổi là cách
                                    -- tiền sân bị bịa thêm cho khung sân miễn phí.
                                    (
                                        CASE
                                            WHEN v_has_priced_booking THEN ist.court_cost
                                            ELSE (v_price_per_hour / 2.0) * ist.active_court_count
                                        END
                                        +
                                        (COALESCE(v_court_fee_addon, 0) * ist.active_court_count::numeric / v_total_court_units)
                                    )
                                WHEN v_total_intervals > 0 AND COALESCE(v_court_fee_addon, 0) > 0 THEN
                                    -- Fallback: court bookings don't overlap with intervals
                                    -- (e.g. timezone mismatch). Distribute addon equally per interval.
                                    -- price_per_hour booking cost = 0 (no valid court overlap).
                                    (v_court_fee_addon::numeric / v_total_intervals)
                                ELSE 0
                            END
                    ) / CASE
                            WHEN ist.real_present_count = 0 THEN v_registered_count
                            ELSE ist.real_present_count + v_ghost_count
                        END
                ELSE 0
            END AS court_cost,

            -- B. SHUTTLE FEE — only real attendees
            -- Mẫu số là v_present_court_units / v_present_intervals (xem 3c),
            -- không phải tổng trên mọi interval: chỉ những khung có người
            -- mới có người để nhận phần tiền cầu của mình.
            CASE
                WHEN p.is_present = true AND v_present_court_units > 0 THEN
                    (v_total_shuttle_fee * ist.active_court_count::numeric / v_present_court_units)
                    / ist.real_present_count
                WHEN p.is_present = true AND v_present_intervals > 0 THEN
                    -- Fallback for shuttle when no court overlap either
                    (v_total_shuttle_fee / v_present_intervals) / ist.real_present_count
                ELSE 0
            END AS shuttle_cost,

            CASE WHEN p.is_present = true THEN 1 ELSE 0 END AS is_present_flag

        FROM members m
        CROSS JOIN session_intervals i
        JOIN interval_stats ist ON ist.interval_id = i.id
        LEFT JOIN interval_presence p ON p.interval_id = i.id AND p.member_id = m.id
        JOIN session_registrations r ON r.member_id = m.id AND r.session_id = p_session_id
        LEFT JOIN ghost_members gm ON gm.member_id = m.id
        WHERE i.session_id = p_session_id
    ),

    extra_fee_calc AS (
        SELECT ex.member_id, SUM(ex.amount) AS total_extra
        FROM session_extra_charges ex
        WHERE ex.session_id = p_session_id
        GROUP BY ex.member_id
    )

    SELECT
        mic.mem_id,
        mic.display_name,
        COALESCE(CEIL((SUM(mic.court_cost) + SUM(mic.shuttle_cost) + COALESCE(ef.total_extra, 0)) / 1000.0) * 1000, 0) AS final_total,
        COALESCE(SUM(mic.court_cost), 0)   AS total_court_fee,
        COALESCE(SUM(mic.shuttle_cost), 0) AS total_shuttle_fee,
        COALESCE(ef.total_extra, 0)         AS total_extra_fee,
        COALESCE(SUM(mic.is_present_flag), 0)::INT AS intervals_count
    FROM member_interval_costs mic
    LEFT JOIN extra_fee_calc ef ON ef.member_id = mic.mem_id
    GROUP BY mic.mem_id, mic.display_name, ef.total_extra
    ORDER BY mic.display_name ASC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_qr_status(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_type TEXT;
    v_target_amount NUMERIC; -- Số tiền mục tiêu cần thu của mã này
    v_current_remaining NUMERIC; -- Số nợ thực tế còn lại trong DB
    v_paid_progress NUMERIC; -- Số tiền đã trả được cho mục tiêu này
    v_details JSONB;
BEGIN
    -- 1. CASE SINGLE (CL...)
    IF p_code LIKE 'CL%' THEN
        SELECT 
            'single',
            scs.final_amount, -- Với Single, mục tiêu luôn là Tổng bill
            (scs.final_amount - scs.paid_amount), -- Nợ còn lại
            jsonb_build_array(
                jsonb_build_object(
                    'name', m.display_name,
                    'amount', scs.final_amount, -- Tổng nợ gốc
                    'remaining', (scs.final_amount - scs.paid_amount), -- Còn nợ
                    'status', scs.status
                )
            )
        INTO v_type, v_target_amount, v_current_remaining, v_details
        FROM session_costs_snapshot scs
        JOIN members m ON m.id = scs.member_id
        WHERE scs.payment_code = p_code;
        
        -- Với Single, paid_progress chính là tổng đã trả
        v_paid_progress := v_target_amount - v_current_remaining;

    -- 2. CASE GROUP (GR...)
    ELSIF p_code LIKE 'GR%' THEN
        -- Bước 1: Lấy mục tiêu ban đầu của Group (Lúc tạo mã nợ bao nhiêu?)
        SELECT total_amount INTO v_target_amount
        FROM group_payment_requests
        WHERE group_code = p_code;

        -- Bước 2: Tính tổng nợ THỰC TẾ hiện tại của các thành viên trong list
        SELECT 
            'group',
            COALESCE(SUM(s.final_amount - s.paid_amount), 0),
            jsonb_agg(
                jsonb_build_object(
                    'name', m.display_name,
                    'amount', (s.final_amount - s.paid_amount), -- Hiển thị số tiền CÒN PHẢI TRẢ cho user dễ biết
                    'status', s.status
                ) ORDER BY s.status DESC
            )
        INTO v_type, v_current_remaining, v_details
        FROM group_payment_requests g
        JOIN session_costs_snapshot s ON s.id = ANY(g.snapshot_ids)
        JOIN members m ON m.id = s.member_id
        WHERE g.group_code = p_code;

        -- Bước 3: Tính xem đã trả được bao nhiêu cho cái Target đó
        -- Ví dụ: Target 30k. Thực tế còn nợ 30k -> Progress = 0
        -- User trả 10k -> Thực tế còn nợ 20k -> Progress = 30 - 20 = 10k.
        v_paid_progress := GREATEST(0, v_target_amount - v_current_remaining);

    ELSE
        RETURN jsonb_build_object('found', false);
    END IF;

    -- 3. Return Result
    IF v_type IS NULL THEN
        RETURN jsonb_build_object('found', false);
    END IF;

    RETURN jsonb_build_object(
        'found', true,
        'type', v_type,
        'code', p_code,
        'total', v_target_amount, -- Số tiền cần thanh toán cho QR này
        'paid', v_paid_progress,  -- Số tiền đã vào (tương ứng với QR này)
        'remaining', v_current_remaining, -- Số tiền còn thiếu
        'success', (v_current_remaining <= 1000), -- Cho phép sai số 1000đ
        'details', v_details
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_session_completion()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_unpaid_count INT;
BEGIN
    -- Chỉ chạy khi trạng thái snapshot thay đổi thành 'paid'
    IF NEW.status = 'paid' THEN
        -- Đếm xem trong session này còn ai CHƯA paid không (trừ người vừa update xong)
        SELECT COUNT(*) INTO v_unpaid_count
        FROM session_costs_snapshot
        WHERE session_id = NEW.session_id 
          AND status != 'paid'
          AND id != NEW.id; -- Trừ bản ghi hiện tại ra cho chắc

        -- Nếu không còn ai nợ (count = 0) -> Update Session thành DONE
        IF v_unpaid_count = 0 THEN
            UPDATE sessions 
            SET status = 'done', updated_at = NOW()
            WHERE id = NEW.session_id AND status = 'waiting_for_payment';
        END IF;
    END IF;
    
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_group_payment(p_snapshot_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_total NUMERIC := 0;
    v_code TEXT;
    v_fingerprint TEXT;
    v_sorted_ids UUID[];
    v_existing_group_code TEXT;
BEGIN
    -- 1. Tính tổng tiền hiện tại
    SELECT COALESCE(SUM(final_amount - paid_amount), 0)
    INTO v_total
    FROM session_costs_snapshot
    WHERE id = ANY(p_snapshot_ids);

    IF v_total <= 0 THEN
        RAISE EXCEPTION 'Số tiền thanh toán không hợp lệ (bằng 0 hoặc đã trả hết).';
    END IF;

    -- 2. Tạo "Vân tay" (Fingerprint) từ danh sách ID đã sắp xếp
    -- Sắp xếp để đảm bảo chọn [A, B] hay [B, A] đều ra cùng 1 mã
    SELECT array_agg(x ORDER BY x) INTO v_sorted_ids FROM unnest(p_snapshot_ids) x;
    v_fingerprint := md5(array_to_string(v_sorted_ids, ','));

    -- 3. CƠ CHẾ CHỐNG SPAM: Kiểm tra mã cũ còn hạn
    SELECT group_code INTO v_existing_group_code
    FROM group_payment_requests
    WHERE fingerprint = v_fingerprint 
      AND expires_at > now(); -- Chỉ lấy mã còn sống

    -- 4. Nếu tìm thấy mã cũ -> TÁI SỬ DỤNG (REUSE)
    IF v_existing_group_code IS NOT NULL THEN
        -- Cập nhật lại số tiền (đề phòng Admin vừa sửa giá thủ công)
        UPDATE group_payment_requests 
        SET total_amount = v_total 
        WHERE group_code = v_existing_group_code;

        -- Trả về mã cũ, KHÔNG TẠO DÒNG MỚI
        RETURN jsonb_build_object(
            'group_code', v_existing_group_code,
            'total_amount', v_total
        );
    END IF;

    -- 5. Nếu chưa có -> Mới tạo dòng mới
    v_code := 'GR' || substr(md5(random()::text || clock_timestamp()::text), 1, 6);
    v_code := upper(v_code);

    INSERT INTO group_payment_requests (
        group_code, 
        snapshot_ids, 
        total_amount, 
        fingerprint,
        expires_at
    )
    VALUES (
        v_code, 
        p_snapshot_ids, 
        v_total, 
        v_fingerprint,
        now() + interval '1 day' -- Mã tồn tại 1 ngày
    );

    RETURN jsonb_build_object(
        'group_code', v_code,
        'total_amount', v_total
    );
END;
$function$;

-- The 7-argument overload (no p_court_fee_addon) is dropped: it was dead
-- code once CreateSessionView.vue moved to the 8-argument call, and having
-- both left PostgREST to disambiguate overloads by argument count, which
-- is fragile. IF EXISTS makes this a no-op on a fresh rebuild (the
-- function was never created in this run) and a real drop against a
-- database where it still exists from an earlier export.
DROP FUNCTION IF EXISTS public.create_session_with_bookings(text, timestamp with time zone, timestamp with time zone, numeric, numeric, uuid, jsonb);

CREATE OR REPLACE FUNCTION public.create_session_with_bookings(p_title text, p_start_time timestamp with time zone, p_end_time timestamp with time zone, p_price_per_hour numeric, p_shuttle_fee numeric, p_created_by uuid, p_bookings jsonb, p_court_fee_addon numeric DEFAULT 0)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_session_id UUID;
    v_interval_start TIMESTAMPTZ;
    v_interval_end TIMESTAMPTZ;
    v_idx INT := 0;
    v_booking_item JSONB;
    v_court TEXT;
BEGIN
    -- Cùng mức bảo vệ với mọi RPC ghi buổi khác của nhánh này. Route
    -- /create-session đã là requiresAuth + requiresAdmin, nên guard này chỉ
    -- nói ở tầng database đúng thứ ứng dụng đã có ý định; nó không đóng
    -- thêm đường nào mà UI đang dùng.
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    -- Hai guard dưới đây kiểm tra cùng thứ mà set_session_court_bookings
    -- kiểm tra, và phải chạy TRƯỚC khi ghi bất cứ dòng nào: đây là đường
    -- tạo buổi duy nhất, và CreateSessionView hiển thị nguyên văn
    -- error.message cho người dùng -- để CHECK constraint tự chặn thì
    -- người dùng nhận một chuỗi 23514 tiếng Anh.
    IF p_bookings IS NOT NULL AND jsonb_array_length(p_bookings) > 0 THEN
        -- Một sân không tên là vô nghĩa, và mặc định lặng lẽ về 'Sân 1' còn
        -- tệ hơn im lặng: nó đặt cho người dùng một cái tên họ không gõ, và
        -- hai khung đều không tên sẽ cùng thành 'Sân 1' rồi báo "trùng giờ"
        -- -- một lỗi nói về thứ admin không hề làm. Nhận cùng một luật với
        -- set_session_court_bookings, hàm sửa chính những dòng này: buổi nào
        -- tạo được thì phải sửa lại được.
        IF EXISTS (
            SELECT 1 FROM jsonb_array_elements(p_bookings) e
            WHERE e->>'court_name' IS NULL OR e->>'court_name' ~ '^\s*$'
        ) THEN
            RAISE EXCEPTION 'Thiếu tên sân (court_name) trong dữ liệu đặt sân';
        END IF;

        -- Giờ kết thúc phải sau giờ bắt đầu.
        SELECT e->>'court_name' INTO v_court
        FROM jsonb_array_elements(p_bookings) e
        WHERE (e->>'end_time')::timestamptz <= (e->>'start_time')::timestamptz
        LIMIT 1;
        IF v_court IS NOT NULL THEN
            RAISE EXCEPTION 'Giờ kết thúc phải sau giờ bắt đầu (sân "%")', v_court;
        END IF;

        -- Khung sân phải nằm TRONG giờ của buổi. refresh_interval_courts cắt
        -- overlap bằng LEAST/GREATEST, nên phần thò ra ngoài biến mất TRƯỚC khi
        -- tới interval nào: một sân 10:00-14:00 giá 120000/h trên buổi
        -- 11:00-12:00 ghi đủ 480000 vào session_court_bookings nhưng chỉ 120000
        -- được chia. Ở đây view ĐỒNG Ý với engine -- cả hai đọc court_cost đã bị
        -- cắt -- nên không màn hình nào hiện ra con số thật; chỗ duy nhất còn
        -- giữ sự thật là start_time/end_time của chính dòng booking.
        -- Trường hợp cực đoan tệ hơn: khung không chạm interval nào đẩy
        -- v_total_court_units về 0 và calculate_session_costs rơi vào nhánh
        -- fallback -- nhánh bỏ qua cả court_cost lẫn price_per_hour cũ.
        -- CourtBookingEditor đã chặn (isOutOfBounds), nhưng đó là máy người dùng.
        SELECT e->>'court_name' INTO v_court
        FROM jsonb_array_elements(p_bookings) e
        WHERE (e->>'start_time')::timestamptz < p_start_time
           OR (e->>'end_time')::timestamptz   > p_end_time
        LIMIT 1;
        IF v_court IS NOT NULL THEN
            RAISE EXCEPTION 'Khung giờ của sân "%" nằm ngoài giờ của buổi', v_court;
        END IF;

        -- Hai khung cùng một sân mà chồng giờ nhau thì tiền sân bị tính hai
        -- lần: một giờ sân 120000 thành 240000.
        WITH b AS (
            SELECT e->>'court_name' AS court,
                   (e->>'start_time')::timestamptz AS st,
                   (e->>'end_time')::timestamptz   AS et,
                   ord
            FROM jsonb_array_elements(p_bookings) WITH ORDINALITY t(e, ord)
        )
        SELECT x.court INTO v_court
        FROM b x JOIN b y ON y.ord > x.ord
        WHERE x.court = y.court AND x.st < y.et AND x.et > y.st
        LIMIT 1;
        IF v_court IS NOT NULL THEN
            RAISE EXCEPTION 'Sân "%" bị đặt trùng giờ', v_court;
        END IF;
    END IF;

    INSERT INTO sessions (
        title, start_time, end_time, price_per_hour, shuttle_fee_total,
        court_fee_addon, created_by, status
    )
    -- Ba cột tiền này là NOT NULL DEFAULT 0. NULL từ client là một trường bị
    -- thiếu chứ không phải một ý định, và 0 đúng là mặc định mà chính cột đã
    -- khai báo -- nên COALESCE về 0 ở đây thay vì để cột ném 23502 tiếng Anh
    -- lên thẳng CreateSessionView. Buổi 0 đồng không âm thầm trôi được nữa:
    -- finalize_session từ chối chốt một buổi không có gì để chia.
    VALUES (
        p_title, p_start_time, p_end_time,
        COALESCE(p_price_per_hour, 0), COALESCE(p_shuttle_fee, 0),
        COALESCE(p_court_fee_addon, 0), p_created_by, 'open'
    )
    RETURNING id INTO v_session_id;

    v_interval_start := p_start_time;

    WHILE v_interval_start < p_end_time LOOP
        v_interval_end := v_interval_start + INTERVAL '30 minutes';

        IF v_interval_end > p_end_time THEN
            v_interval_end := p_end_time;
        END IF;

        INSERT INTO session_intervals (session_id, start_time, end_time, idx, active_court_count)
        VALUES (v_session_id, v_interval_start, v_interval_end, v_idx, 0);

        v_interval_start := v_interval_end;
        v_idx := v_idx + 1;
    END LOOP;

    IF p_bookings IS NOT NULL AND jsonb_array_length(p_bookings) > 0 THEN
        FOR v_booking_item IN SELECT * FROM jsonb_array_elements(p_bookings)
        LOOP
            INSERT INTO session_court_bookings (session_id, court_name, start_time, end_time, price_per_hour)
            VALUES (
                v_session_id,
                v_booking_item->>'court_name',
                (v_booking_item->>'start_time')::TIMESTAMPTZ,
                (v_booking_item->>'end_time')::TIMESTAMPTZ,
                COALESCE((v_booking_item->>'price_per_hour')::numeric, 0)
            );
        END LOOP;
    ELSE
        INSERT INTO session_court_bookings (session_id, start_time, end_time, court_name)
        VALUES (v_session_id, p_start_time, p_end_time, 'Sân 1 (Mặc định)');
    END IF;

    PERFORM refresh_interval_courts(v_session_id);

    RETURN v_session_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_session_court_bookings(p_session_id uuid, p_bookings jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_status TEXT;
    v_court  TEXT;
    v_start  TIMESTAMPTZ;
    v_end    TIMESTAMPTZ;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    SELECT s.status::text, s.start_time, s.end_time
    INTO v_status, v_start, v_end
    FROM sessions s WHERE s.id = p_session_id;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Không tìm thấy buổi: %', p_session_id;
    END IF;
    IF v_status <> 'open' THEN
        RAISE EXCEPTION 'Không thể sửa sân khi buổi đang ở trạng thái "%".', v_status;
    END IF;

    -- Payload NULL là dữ liệu hỏng, không phải một ý định. jsonb_array_elements(NULL)
    -- trả về 0 dòng, nên mọi guard bên dưới đều "đạt" một cách vô nghĩa, DELETE
    -- vẫn chạy và cả buổi mất sạch tiền sân mà không có lỗi nào.
    -- '[]' thì NGƯỢC LẠI là hợp lệ và phải giữ nguyên như vậy: admin bỏ hết sân
    -- để quay về tính tiền bằng court_fee_addon là một thao tác có thật.
    IF p_bookings IS NULL THEN
        RAISE EXCEPTION 'Thiếu dữ liệu đặt sân (bookings)';
    END IF;

    -- Một sân không tên là vô nghĩa. Thiếu key, JSON null, hoặc chỉ có
    -- khoảng trắng (kể cả tab, xuống dòng -- trim() một tham số chỉ cắt
    -- ký tự space 0x20, không cắt các khoảng trắng khác) đều phải bị chặn
    -- ở đây, trước khi ghi -- không lặng lẽ mặc định về 'Sân 1' như
    -- create_session_with_bookings vẫn làm. IS NULL vẫn cần giữ riêng vì
    -- '~' so với NULL cho ra NULL chứ không phải true, nên regex một mình
    -- sẽ để lọt key bị thiếu.
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_bookings) e
        WHERE e->>'court_name' IS NULL OR e->>'court_name' ~ '^\s*$'
    ) THEN
        RAISE EXCEPTION 'Thiếu tên sân (court_name) trong dữ liệu đặt sân';
    END IF;

    -- Giờ kết thúc phải sau giờ bắt đầu. session_court_bookings_time_order_check
    -- cũng chặn, nhưng nó ném 23514 kèm chuỗi tiếng Anh thẳng lên màn hình.
    SELECT e->>'court_name' INTO v_court
    FROM jsonb_array_elements(p_bookings) e
    WHERE (e->>'end_time')::timestamptz <= (e->>'start_time')::timestamptz
    LIMIT 1;
    IF v_court IS NOT NULL THEN
        RAISE EXCEPTION 'Giờ kết thúc phải sau giờ bắt đầu (sân "%")', v_court;
    END IF;

    -- Khung sân phải nằm TRONG giờ của buổi. refresh_interval_courts cắt
    -- overlap bằng LEAST/GREATEST, nên phần thò ra ngoài biến mất TRƯỚC khi
    -- tới interval nào: một sân 10:00-14:00 giá 120000/h trên buổi
    -- 11:00-12:00 ghi đủ 480000 vào session_court_bookings nhưng chỉ 120000
    -- được chia. Ở đây view ĐỒNG Ý với engine -- cả hai đọc court_cost đã bị
    -- cắt -- nên không màn hình nào hiện ra con số thật; chỗ duy nhất còn
    -- giữ sự thật là start_time/end_time của chính dòng booking.
    -- Trường hợp cực đoan tệ hơn: khung không chạm interval nào đẩy
    -- v_total_court_units về 0 và calculate_session_costs rơi vào nhánh
    -- fallback -- nhánh bỏ qua cả court_cost lẫn price_per_hour cũ.
    -- CourtBookingEditor đã chặn (isOutOfBounds), nhưng đó là máy người dùng.
    SELECT e->>'court_name' INTO v_court
    FROM jsonb_array_elements(p_bookings) e
    WHERE (e->>'start_time')::timestamptz < v_start
       OR (e->>'end_time')::timestamptz   > v_end
    LIMIT 1;
    IF v_court IS NOT NULL THEN
        RAISE EXCEPTION 'Khung giờ của sân "%" nằm ngoài giờ của buổi', v_court;
    END IF;

    -- Hai khung cùng một sân mà chồng giờ nhau thì refresh_interval_courts
    -- cộng cả hai vào cùng một interval: một giờ sân 120000 bị tính thành
    -- 240000. src/utils/courtCost.ts đã chặn, nhưng đó là máy người dùng.
    WITH b AS (
        SELECT e->>'court_name' AS court,
               (e->>'start_time')::timestamptz AS st,
               (e->>'end_time')::timestamptz   AS et,
               ord
        FROM jsonb_array_elements(p_bookings) WITH ORDINALITY t(e, ord)
    )
    SELECT x.court INTO v_court
    FROM b x JOIN b y ON y.ord > x.ord
    WHERE x.court = y.court AND x.st < y.et AND x.et > y.st
    LIMIT 1;
    IF v_court IS NOT NULL THEN
        RAISE EXCEPTION 'Sân "%" bị đặt trùng giờ', v_court;
    END IF;

    DELETE FROM session_court_bookings WHERE session_id = p_session_id;

    INSERT INTO session_court_bookings (session_id, court_name, start_time, end_time, price_per_hour)
    SELECT
        p_session_id,
        e->>'court_name',
        (e->>'start_time')::timestamptz,
        (e->>'end_time')::timestamptz,
        COALESCE((e->>'price_per_hour')::numeric, 0)
    FROM jsonb_array_elements(p_bookings) e;

    PERFORM refresh_interval_courts(p_session_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_session_details(p_session_id uuid, p_title text, p_status session_status, p_court_fee_addon numeric, p_start_time timestamp with time zone, p_end_time timestamp with time zone, p_bookings jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_status TEXT;
    v_start  TIMESTAMPTZ;
    v_end    TIMESTAMPTZ;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    SELECT s.status::text, s.start_time, s.end_time
    INTO v_status, v_start, v_end
    FROM sessions s WHERE s.id = p_session_id;

    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Không tìm thấy buổi: %', p_session_id;
    END IF;
    IF v_status <> 'open' THEN
        RAISE EXCEPTION 'Không thể sửa buổi khi đang ở trạng thái "%".', v_status;
    END IF;

    -- Ba bước dưới đây trước kia là ba lời gọi PostgREST rời nhau từ
    -- SessionDetailView: dựng lại interval, UPDATE sessions, ghi sân. Hỏng ở
    -- giữa thì điểm danh đã bị xóa còn hai bước sau bị bỏ dở, và buổi ở lại
    -- trạng thái không ai dựng lại được. Gộp vào một hàm là gộp vào một
    -- transaction: hỏng bước nào thì cuộn lại hết.
    --
    -- Chỉ dựng lại interval khi giờ THẬT SỰ đổi: recreate_session_intervals
    -- xóa toàn bộ điểm danh, không được chạy khi admin chỉ sửa tiêu đề.
    IF p_start_time IS DISTINCT FROM v_start OR p_end_time IS DISTINCT FROM v_end THEN
        PERFORM recreate_session_intervals(p_session_id, p_start_time, p_end_time);
    END IF;

    -- Ghi sân SAU khi interval đã dời sang khung giờ mới (để
    -- refresh_interval_courts bên trong nó tính tiền theo đúng khung mới) và
    -- TRƯỚC khi đổi status (nó từ chối buổi không còn 'open').
    PERFORM set_session_court_bookings(p_session_id, p_bookings);

    -- court_fee_addon là NOT NULL DEFAULT 0. SessionDetailView bind nó bằng
    -- v-model.number trên một input type="number", nên xóa trắng ô đó gửi
    -- lên NULL -- và saveSession in nguyên văn error.message, tức là người
    -- dùng nhận một chuỗi 23502 tiếng Anh. COALESCE về đúng DEFAULT mà cột
    -- đã khai báo, y như create_session_with_bookings vẫn làm; NOT NULL vẫn
    -- là chốt chặn cho mọi writer khác.
    UPDATE sessions
    SET title           = p_title,
        status          = p_status,
        court_fee_addon = COALESCE(p_court_fee_addon, 0),
        updated_at      = now()
    WHERE id = p_session_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_session_shuttle_usage(p_session_id uuid, p_usage jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_status TEXT;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    SELECT status::text INTO v_status FROM sessions WHERE id = p_session_id;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Không tìm thấy buổi: %', p_session_id;
    END IF;
    IF v_status <> 'open' THEN
        RAISE EXCEPTION 'Không thể sửa tiền cầu khi buổi đang ở trạng thái "%".', v_status;
    END IF;

    -- Mỗi phần tử phải có đủ used/tube_price/per_tube và hợp lệ -- thiếu
    -- (NULL) thì SUM() bên dưới sẽ lặng lẽ bỏ qua phần tử đó (đóng góp 0)
    -- trong khi nó vẫn được lưu trong shuttle_usage, làm breakdown và tổng
    -- lệch nhau mà không có tín hiệu gì; used âm thì lặng lẽ trừ tiền;
    -- per_tube = 0 thì NULLIF bên dưới cũng lặng lẽ biến phần tử thành 0.
    -- Từ chối cả ba trước khi ghi.
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_usage) e WHERE e->>'used' IS NULL) THEN
        RAISE EXCEPTION 'Thiếu số lượng ống cầu (used) trong dữ liệu tiền cầu';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_usage) e WHERE e->>'tube_price' IS NULL) THEN
        RAISE EXCEPTION 'Thiếu giá ống cầu (tube_price) trong dữ liệu tiền cầu';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_usage) e WHERE e->>'per_tube' IS NULL) THEN
        RAISE EXCEPTION 'Thiếu số cầu mỗi ống (per_tube) trong dữ liệu tiền cầu';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_usage) e WHERE (e->>'used')::numeric < 0) THEN
        RAISE EXCEPTION 'Số lượng ống cầu (used) không được âm';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_usage) e WHERE (e->>'per_tube')::numeric <= 0) THEN
        RAISE EXCEPTION 'Số cầu mỗi ống (per_tube) phải lớn hơn 0';
    END IF;
    -- tube_price âm thuộc đúng nhóm "lặng lẽ trừ tiền" mà các guard trên
    -- sinh ra để chặn: shuttle_fee_total ra số âm và tiền cầu của từng
    -- thành viên cũng âm theo.
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_usage) e WHERE (e->>'tube_price')::numeric < 0) THEN
        RAISE EXCEPTION 'Giá ống cầu (tube_price) không được âm';
    END IF;

    -- Breakdown và tổng tiền được ghi trong cùng một lệnh, nên không có
    -- đường nào để hai giá trị lệch nhau. Tổng được làm tròn một lần, về
    -- nguyên đồng, sau khi cộng hết -- không làm tròn từng phần tử.
    UPDATE sessions
    SET shuttle_usage = p_usage,
        shuttle_fee_total = ROUND(COALESCE((
            SELECT SUM(
                (e->>'tube_price')::numeric
                / NULLIF((e->>'per_tube')::numeric, 0)
                * (e->>'used')::numeric
            )
            FROM jsonb_array_elements(p_usage) e
        ), 0)),
        updated_at = now()
    WHERE id = p_session_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finalize_session(p_session_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    r RECORD;
    v_payment_code TEXT;
    v_rows INT := 0;
    v_shuttle_split NUMERIC := 0;
BEGIN
    -- Function runs as its owner, so it must check the caller itself.
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    -- 1. Update Session Status
    UPDATE sessions 
    SET status = 'waiting_for_payment', updated_at = NOW()
    WHERE id = p_session_id;

    -- 2. Loop tính toán
    FOR r IN SELECT * FROM calculate_session_costs(p_session_id)
    LOOP
        v_shuttle_split := v_shuttle_split + r.total_shuttle_fee;

        IF r.final_total > 0 THEN -- Hoặc <> 0 nếu chấp nhận âm? Thường nợ âm thì host trả tiền mặt, ko tạo QR.
            v_rows := v_rows + 1;
            v_payment_code := 'CL' || substr(md5(random()::text), 1, 6); 

            INSERT INTO session_costs_snapshot (
                session_id, 
                member_id, 
                final_amount, 
                payment_code, 
                status,
                court_fee_amount,
                shuttle_fee_amount,
                extra_fee_amount -- [MỚI]
            )
            VALUES (
                p_session_id,
                r.member_id,
                r.final_total,
                upper(v_payment_code),
                'pending',
                r.total_court_fee,
                r.total_shuttle_fee,
                r.total_extra_fee -- [MỚI]
            )
            ON CONFLICT (session_id, member_id) DO UPDATE
            SET
                final_amount = EXCLUDED.final_amount,
                court_fee_amount = EXCLUDED.court_fee_amount,
                shuttle_fee_amount = EXCLUDED.shuttle_fee_amount,
                extra_fee_amount = EXCLUDED.extra_fee_amount,
                -- Recompute status: re-finalizing after a price change must not
                -- leave a row marked 'paid' while it owes money again.
                status = CASE
                    WHEN session_costs_snapshot.paid_amount >= EXCLUDED.final_amount
                        THEN 'paid'::public.payment_status
                    WHEN session_costs_snapshot.paid_amount > 0
                        THEN 'partial'::public.payment_status
                    ELSE 'pending'::public.payment_status
                END;
        END IF;
    END LOOP;

    -- 3. Chốt mà không ghi được dòng nợ nào nghĩa là buổi đã sang
    -- "waiting_for_payment" trong khi không ai nợ đồng nào, không có QR nào
    -- được tạo và không có gì để đòi -- im lặng hoàn toàn. Hình dạng này gần
    -- như luôn là quên nhập tiền chứ không phải một buổi miễn phí thật.
    -- RAISE ở đây hủy cả lời gọi, nên UPDATE trạng thái ở bước 1 cũng bị
    -- cuộn lại và buổi vẫn ở nguyên trạng thái cũ (được khóa bằng test).
    IF v_rows = 0 THEN
        RAISE EXCEPTION 'Buổi này không có khoản nào để chia cho thành viên. Kiểm tra lại giá sân và phụ thu tiền sân (court_fee_addon) trước khi chốt.';
    END IF;

    -- 4. Tiền cầu chỉ chia cho người CÓ MẶT. Buổi mà không ai được điểm
    -- danh (mọi người đăng ký đều là ghost) vẫn có tiền sân để chia, nên
    -- guard ở trên KHÔNG nổ và buổi chốt sạch sẽ với nguyên shuttle_fee_total
    -- không đòi của ai. Đó gần như luôn là quên điểm danh chứ không phải một
    -- buổi mua cầu rồi không ai đánh. RAISE cuộn lại cả UPDATE trạng thái ở
    -- bước 1, y như guard trên.
    IF v_shuttle_split = 0
       AND COALESCE((SELECT s.shuttle_fee_total FROM sessions s WHERE s.id = p_session_id), 0) > 0 THEN
        RAISE EXCEPTION 'Buổi này có tiền cầu nhưng chưa ai được điểm danh, không có ai để chia. Điểm danh trước khi chốt.';
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  INSERT INTO public.members (user_id, display_name, role, is_active)
  VALUES (
    new.id, -- Lấy ID từ bên Auth
    COALESCE(new.raw_user_meta_data->>'full_name', new.email), -- Lấy tên hoặc email làm tên hiển thị
    'member', -- Mặc định là member thường (Muốn admin thì sửa tay trong DB sau)
    true
  );
  RETURN new;
END;
$function$;

CREATE OR REPLACE FUNCTION public.prevent_change_on_locked_session()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_session_id UUID;
    v_status TEXT; -- hoặc session_status
BEGIN
    -- 1. Tìm Session ID
    IF TG_TABLE_NAME = 'interval_presence' THEN
        SELECT si.session_id INTO v_session_id
        FROM session_intervals si
        WHERE si.id = COALESCE(NEW.interval_id, OLD.interval_id);
        
    ELSIF TG_TABLE_NAME = 'session_registrations' THEN
        v_session_id := COALESCE(NEW.session_id, OLD.session_id);
    END IF;

    -- 2. Kiểm tra trạng thái Session
    SELECT status::text INTO v_status FROM sessions WHERE id = v_session_id;

    IF v_status != 'open' THEN
        RAISE EXCEPTION 'Session đang khóa (Status: %). Không thể chỉnh sửa.', v_status;
    END IF;

    -- [QUAN TRỌNG] Logic Return chuẩn cho Trigger
    IF (TG_OP = 'DELETE') THEN
        RETURN OLD; -- Nếu xóa, phải trả về OLD
    END IF;
    
    RETURN NEW; -- Nếu thêm/sửa, trả về NEW
END;
$function$;

CREATE OR REPLACE FUNCTION public.recreate_session_intervals(p_session_id uuid, p_start_time timestamp with time zone, p_end_time timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
  v_interval_start TIMESTAMPTZ;
  v_interval_end   TIMESTAMPTZ;
  v_idx            INT := 0;
BEGIN
  -- Câu lệnh ĐẦU TIÊN của hàm này xóa sạch điểm danh của cả buổi, nên nó
  -- phải hỏi quyền trước khi làm bất cứ gì. update_session_details gọi hàm
  -- này lồng bên trong: cả hai đều SECURITY DEFINER cùng một owner, và
  -- auth.uid() đọc GUC request.jwt.claims của phiên chứ không đọc
  -- current_user, nên lời gọi lồng vẫn thấy đúng người gọi thật
  -- (15_update_session_details.test.sql pin điều này).
  IF NOT EXISTS (
    SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
  ) THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;

  -- 1. Delete presence records for old intervals (cascade-safe manual delete)
  DELETE FROM interval_presence
  WHERE interval_id IN (
    SELECT id FROM session_intervals WHERE session_id = p_session_id
  );

  -- 2. Delete old intervals
  DELETE FROM session_intervals WHERE session_id = p_session_id;

  -- 3. Update session start/end times
  UPDATE sessions
  SET start_time = p_start_time,
      end_time   = p_end_time,
      updated_at = now()
  WHERE id = p_session_id;

  -- 4. Create new 30-min intervals
  v_interval_start := p_start_time;
  WHILE v_interval_start < p_end_time LOOP
    v_interval_end := v_interval_start + INTERVAL '30 minutes';
    IF v_interval_end > p_end_time THEN
      v_interval_end := p_end_time;
    END IF;

    INSERT INTO session_intervals (session_id, start_time, end_time, idx, active_court_count)
    VALUES (p_session_id, v_interval_start, v_interval_end, v_idx, 0);

    v_interval_start := v_interval_end;
    v_idx := v_idx + 1;
  END LOOP;

  -- 5. Recalculate active_court_count from existing court bookings
  PERFORM refresh_interval_courts(p_session_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.refresh_interval_courts(p_session_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
BEGIN
    -- Update lại active_court_count VÀ court_cost cho từng interval thuộc session đó.
    -- active_court_count: đếm số sân phủ interval (hành vi cũ, giữ nguyên).
    -- court_cost: tổng tiền thật của các sân phủ interval, tính theo số giờ overlap.
    --   Buổi cũ có price_per_hour = 0 nên court_cost = 0, và
    --   calculate_session_costs sẽ rơi về công thức cũ.
    UPDATE session_intervals si
    SET active_court_count = (
        SELECT COUNT(*)
        FROM session_court_bookings b
        WHERE b.session_id = p_session_id
          -- Logic Overlap: Booking bắt đầu trước khi Interval kết thúc
          -- VÀ Booking kết thúc sau khi Interval bắt đầu
          AND b.start_time < si.end_time
          AND b.end_time > si.start_time
    ),
    court_cost = COALESCE((
        SELECT SUM(
            b.price_per_hour
            * EXTRACT(epoch FROM (
                LEAST(b.end_time, si.end_time) - GREATEST(b.start_time, si.start_time)
              )) / 3600.0
        )
        FROM session_court_bookings b
        WHERE b.session_id = p_session_id
          AND b.start_time < si.end_time
          AND b.end_time > si.start_time
    ), 0)
    WHERE si.session_id = p_session_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.remove_member_from_session(p_session_id uuid, p_member_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_status TEXT;
BEGIN
    -- Function runs as its owner, so it must check the caller itself.
    IF NOT EXISTS (
        SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin'
    ) THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;

    -- 1. Kiểm tra trạng thái Session (Chỉ cho xóa khi OPEN)
    SELECT status::text INTO v_status FROM sessions WHERE id = p_session_id;
    
    IF v_status != 'open' THEN
        RAISE EXCEPTION 'Không thể xóa thành viên khi Session đang ở trạng thái "%". Vui lòng mở lại session trước.', v_status;
    END IF;

    -- 2. Xóa Extra Charges (Tiền nước/nợ riêng)
    DELETE FROM session_extra_charges 
    WHERE session_id = p_session_id AND member_id = p_member_id;

    -- 3. Xóa Interval Presence (Điểm danh)
    DELETE FROM interval_presence 
    WHERE member_id = p_member_id
      AND interval_id IN (
          SELECT id FROM session_intervals WHERE session_id = p_session_id
      );

    -- 4. Xóa Snapshot (Nếu đã lỡ tính toán tiền nong trước đó)
    -- Chỉ xóa nếu chưa thanh toán (status != 'paid') để an toàn
    DELETE FROM session_costs_snapshot 
    WHERE session_id = p_session_id AND member_id = p_member_id AND status != 'paid';

    -- 5. Cuối cùng: Xóa Registration
    DELETE FROM session_registrations 
    WHERE session_id = p_session_id AND member_id = p_member_id;

END;
$function$;

CREATE OR REPLACE FUNCTION public.trigger_refresh_courts()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    PERFORM refresh_interval_courts(COALESCE(NEW.session_id, OLD.session_id));
    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.prevent_charge_for_unregistered_member()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- calculate_session_costs join session_registrations, nên một dòng
    -- session_extra_charges của người CHƯA đăng ký buổi không bao giờ tới
    -- được hóa đơn của ai: không lỗi, không cảnh báo, tiền biến mất.
    -- Chặn ở tầng bảng chứ không ở RPC vì SessionExtraCharges.vue ghi thẳng
    -- vào bảng qua PostgREST, không đi qua RPC nào. CHECK constraint không
    -- làm được việc này (CHECK không được chứa subquery); khóa ngoại ghép
    -- (session_id, member_id) thì làm được nhưng chỉ ném 23503 tiếng Anh.
    IF NOT EXISTS (
        SELECT 1 FROM session_registrations r
        WHERE r.session_id = NEW.session_id AND r.member_id = NEW.member_id
    ) THEN
        RAISE EXCEPTION 'Thành viên này chưa đăng ký buổi, không thể thêm phụ thu';
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.prevent_presence_for_unregistered_member()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Cùng một kiểu hỏng như prevent_charge_for_unregistered_member, nhưng ở
    -- phía MẪU SỐ: calculate_session_costs join session_registrations nên chỉ
    -- người đã đăng ký mới ra hóa đơn, còn số người có mặt trong mỗi interval
    -- lại đếm từ interval_presence. Một dòng điểm danh của người chưa đăng ký
    -- chia nhỏ tiền của cả buổi thêm một suất rồi vứt suất đó đi -- không lỗi,
    -- không cảnh báo, tiền biến mất.
    -- Chặn ở tầng bảng vì SessionDetailView.vue ghi thẳng vào interval_presence
    -- qua PostgREST (upsert), không đi qua RPC nào. Khác với bảng
    -- session_extra_charges, dòng ở đây không có session_id: phải lần ngược
    -- interval_id -> session_intervals -> session_id rồi mới tra đăng ký.
    IF NOT EXISTS (
        SELECT 1
        FROM session_intervals i
        JOIN session_registrations r ON r.session_id = i.session_id
        WHERE i.id = NEW.interval_id AND r.member_id = NEW.member_id
    ) THEN
        RAISE EXCEPTION 'Thành viên này chưa đăng ký buổi, không thể điểm danh';
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_updated_at_column()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_session_delete_impact(p_session_id uuid)
 RETURNS TABLE(session_id uuid, registrations_count integer, intervals_count integer, presence_count integer, court_bookings_count integer, extra_charges_count integer, snapshots_count integer, payments_count integer)
 LANGUAGE plpgsql
AS $function$
BEGIN
    RETURN QUERY
    SELECT
        s.id,
        (
            SELECT count(*)::integer
            FROM public.session_registrations r
            WHERE r.session_id = s.id
        ) AS registrations_count,
        (
            SELECT count(*)::integer
            FROM public.session_intervals i
            WHERE i.session_id = s.id
        ) AS intervals_count,
        (
            SELECT count(*)::integer
            FROM public.interval_presence p
            JOIN public.session_intervals i ON i.id = p.interval_id
            WHERE i.session_id = s.id
        ) AS presence_count,
        (
            SELECT count(*)::integer
            FROM public.session_court_bookings b
            WHERE b.session_id = s.id
        ) AS court_bookings_count,
        (
            SELECT count(*)::integer
            FROM public.session_extra_charges ex
            WHERE ex.session_id = s.id
        ) AS extra_charges_count,
        (
            SELECT count(*)::integer
            FROM public.session_costs_snapshot sc
            WHERE sc.session_id = s.id
        ) AS snapshots_count,
        (
            SELECT count(*)::integer
            FROM public.session_payments sp
            JOIN public.session_costs_snapshot sc ON sc.id = sp.snapshot_id
            WHERE sc.session_id = s.id
        ) AS payments_count
    FROM public.sessions s
    WHERE s.id = p_session_id
        AND s.deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Session not found or already deleted';
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.soft_delete_cancelled_session(p_session_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_status text;
    v_deleted_at timestamp with time zone;
    v_impact RECORD;
BEGIN
    SELECT status::text, deleted_at
    INTO v_status, v_deleted_at
    FROM public.sessions
    WHERE id = p_session_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Session not found';
    END IF;

    IF v_deleted_at IS NOT NULL THEN
        RETURN jsonb_build_object(
            'session_id', p_session_id,
            'deleted', false,
            'message', 'already_deleted'
        );
    END IF;

    IF v_status <> 'cancelled' THEN
        RAISE EXCEPTION 'Only cancelled sessions can be deleted';
    END IF;

    SELECT * INTO v_impact
    FROM public.get_session_delete_impact(p_session_id)
    LIMIT 1;

    IF COALESCE(v_impact.payments_count, 0) > 0 THEN
        RAISE EXCEPTION 'Cancelled session still has payment records';
    END IF;

    -- Session-lock trigger only allows mutations while status='open'.
    UPDATE public.sessions
    SET status = 'open',
            updated_at = now()
    WHERE id = p_session_id;

    DELETE FROM public.interval_presence p
    USING public.session_intervals i
    WHERE p.interval_id = i.id
        AND i.session_id = p_session_id;

    DELETE FROM public.session_payments sp
    USING public.session_costs_snapshot sc
    WHERE sp.snapshot_id = sc.id
        AND sc.session_id = p_session_id;

    DELETE FROM public.session_costs_snapshot
    WHERE session_id = p_session_id;

    DELETE FROM public.session_extra_charges
    WHERE session_id = p_session_id;

    DELETE FROM public.session_registrations
    WHERE session_id = p_session_id;

    DELETE FROM public.session_court_bookings
    WHERE session_id = p_session_id;

    DELETE FROM public.session_intervals
    WHERE session_id = p_session_id;

    UPDATE public.sessions
        SET status = 'cancelled',
            deleted_at = now(),
            updated_at = now()
    WHERE id = p_session_id;

    RETURN jsonb_build_object(
        'session_id', p_session_id,
        'deleted', true,
        'registrations_count', COALESCE(v_impact.registrations_count, 0),
        'intervals_count', COALESCE(v_impact.intervals_count, 0),
        'presence_count', COALESCE(v_impact.presence_count, 0),
        'court_bookings_count', COALESCE(v_impact.court_bookings_count, 0),
        'extra_charges_count', COALESCE(v_impact.extra_charges_count, 0),
        'snapshots_count', COALESCE(v_impact.snapshots_count, 0),
        'payments_count', COALESCE(v_impact.payments_count, 0)
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.soft_delete_cancelled_sessions_bulk(p_session_ids uuid[])
 RETURNS TABLE(session_id uuid, deleted boolean, message text)
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_session_id uuid;
BEGIN
    IF p_session_ids IS NULL OR array_length(p_session_ids, 1) IS NULL THEN
        RETURN;
    END IF;

    IF array_length(p_session_ids, 1) > 50 THEN
        RAISE EXCEPTION 'Bulk delete limit exceeded (max 50 sessions per request)';
    END IF;

    FOREACH v_session_id IN ARRAY p_session_ids LOOP
        BEGIN
            PERFORM public.soft_delete_cancelled_session(v_session_id);
            RETURN QUERY SELECT v_session_id, true, 'ok'::text;
        EXCEPTION WHEN OTHERS THEN
            RETURN QUERY SELECT v_session_id, false, SQLERRM;
        END;
    END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.gc_soft_deleted_sessions(p_older_than interval DEFAULT '30 days'::interval)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_session_id uuid;
    v_deleted_count integer := 0;
BEGIN
    FOR v_session_id IN
        SELECT s.id
        FROM public.sessions s
        WHERE s.deleted_at IS NOT NULL
            AND s.deleted_at < now() - p_older_than
    LOOP
        DELETE FROM public.interval_presence p
        USING public.session_intervals i
        WHERE p.interval_id = i.id
            AND i.session_id = v_session_id;

        DELETE FROM public.session_payments sp
        USING public.session_costs_snapshot sc
        WHERE sp.snapshot_id = sc.id
            AND sc.session_id = v_session_id;

        DELETE FROM public.session_costs_snapshot
        WHERE session_id = v_session_id;

        DELETE FROM public.session_extra_charges
        WHERE session_id = v_session_id;

        DELETE FROM public.session_registrations
        WHERE session_id = v_session_id;

        DELETE FROM public.session_court_bookings
        WHERE session_id = v_session_id;

        DELETE FROM public.session_intervals
        WHERE session_id = v_session_id;

        DELETE FROM public.sessions
        WHERE id = v_session_id
            AND deleted_at IS NOT NULL
            AND deleted_at < now() - p_older_than;

        v_deleted_count := v_deleted_count + 1;
    END LOOP;

    RETURN v_deleted_count;
END;
$function$;

DO $do$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
        PERFORM cron.unschedule(jobid)
        FROM cron.job
        WHERE jobname = 'gc_soft_deleted_sessions_daily';

        PERFORM cron.schedule(
            'gc_soft_deleted_sessions_daily',
            '0 3 * * *',
            $job$SELECT public.gc_soft_deleted_sessions(interval '30 days');$job$
        );
    END IF;
EXCEPTION WHEN OTHERS THEN
    -- Non-blocking when pg_cron is not available.
    NULL;
END;
$do$;

CREATE OR REPLACE FUNCTION public.health()
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path = public, pg_temp
AS $function$
  select 1;
$function$;

CREATE OR REPLACE FUNCTION public.list_session_extra_charges(p_session_id uuid)
 RETURNS TABLE(id uuid, session_id uuid, member_id uuid, amount numeric, note text, created_at timestamptz, display_name text)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
  SELECT c.id, c.session_id, c.member_id, c.amount, c.note, c.created_at, m.display_name
  FROM session_extra_charges c
  JOIN sessions s ON s.id = c.session_id AND s.deleted_at IS NULL
  LEFT JOIN members m ON m.id = c.member_id
  WHERE c.session_id = p_session_id
    -- Live costs of a session that is still open are for admins only.
    AND (s.status <> 'open' OR EXISTS (SELECT 1 FROM members a WHERE a.user_id = auth.uid() AND a.role = 'admin'))
  ORDER BY c.created_at ASC, c.id ASC;
$function$;

CREATE OR REPLACE FUNCTION public.add_session_extra_charge(p_session_id uuid, p_member_id uuid, p_amount numeric, p_note text DEFAULT NULL)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_amount IS NULL OR p_amount = 0 THEN RAISE EXCEPTION 'Số tiền phải khác 0'; END IF;
  IF NOT EXISTS (SELECT 1 FROM sessions WHERE id = p_session_id AND deleted_at IS NULL) THEN
    RAISE EXCEPTION 'Không tìm thấy buổi: %', p_session_id;
  END IF;
  -- check_charge_member_registered rejects a member who is not registered for the session.
  INSERT INTO session_extra_charges (session_id, member_id, amount, note)
  VALUES (p_session_id, p_member_id, p_amount, NULLIF(btrim(COALESCE(p_note, '')), ''))
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_session_extra_charge(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  DELETE FROM session_extra_charges WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy khoản phụ thu: %', p_id; END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_bank_configs()
 RETURNS TABLE(id uuid, bank_id text, account_number text, account_name text, template text, is_active boolean)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT b.id, b.bank_id, b.account_number, b.account_name, COALESCE(b.template, 'compact2'), COALESCE(b.is_active, false)
  FROM bank_config b
  ORDER BY COALESCE(b.is_active, false) DESC, b.bank_id ASC, b.id ASC;
$function$;

CREATE OR REPLACE FUNCTION public.add_bank_config(p_bank_id text, p_account_number text, p_account_name text, p_template text DEFAULT 'compact2', p_make_active boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_id uuid; v_first boolean;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF btrim(COALESCE(p_bank_id,'')) = '' OR btrim(COALESCE(p_account_number,'')) = '' OR btrim(COALESCE(p_account_name,'')) = '' THEN
    RAISE EXCEPTION 'Thiếu mã ngân hàng, số tài khoản hoặc tên tài khoản';
  END IF;
  -- Serialise so two concurrent calls cannot leave two active rows.
  PERFORM pg_advisory_xact_lock(hashtext('bank_config'));
  SELECT NOT EXISTS (SELECT 1 FROM bank_config) INTO v_first;
  IF p_make_active OR v_first THEN UPDATE bank_config SET is_active = false WHERE is_active; END IF;
  INSERT INTO bank_config (bank_id, account_number, account_name, template, is_active)
  VALUES (upper(btrim(p_bank_id)), btrim(p_account_number), btrim(p_account_name),
          COALESCE(NULLIF(btrim(COALESCE(p_template,'')), ''), 'compact2'), (p_make_active OR v_first))
  RETURNING bank_config.id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_active_bank_config(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('bank_config'));
  IF NOT EXISTS (SELECT 1 FROM bank_config WHERE id = p_id) THEN
    RAISE EXCEPTION 'Không tìm thấy tài khoản ngân hàng: %', p_id;
  END IF;
  UPDATE bank_config SET is_active = (id = p_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_bank_config(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_was_active boolean;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('bank_config'));
  DELETE FROM bank_config WHERE id = p_id RETURNING COALESCE(is_active,false) INTO v_was_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy tài khoản ngân hàng: %', p_id; END IF;
  -- Keep exactly one active account when any remain.
  IF v_was_active THEN
    UPDATE bank_config SET is_active = true
    WHERE id = (SELECT id FROM bank_config ORDER BY bank_id, id LIMIT 1);
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_members()
 RETURNS TABLE(id uuid, display_name text, role text, is_active boolean, created_at timestamptz, updated_at timestamptz)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT m.id, m.display_name, m.role::text, COALESCE(m.is_active, true), m.created_at, m.updated_at
  FROM members m
  ORDER BY lower(m.display_name), m.id;
$function$;

CREATE OR REPLACE FUNCTION public.get_member(p_id uuid)
 RETURNS TABLE(id uuid, display_name text, role text, is_active boolean, created_at timestamptz, updated_at timestamptz)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT m.id, m.display_name, m.role::text, COALESCE(m.is_active, true), m.created_at, m.updated_at
  FROM members m WHERE m.id = p_id;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_profile()
 RETURNS TABLE(id uuid, role text, display_name text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT m.id, m.role::text, m.display_name FROM members m WHERE m.user_id = auth.uid() LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.add_member(p_display_name text, p_role text DEFAULT 'member', p_is_active boolean DEFAULT true)
 RETURNS TABLE(id uuid, display_name text, role text, is_active boolean, created_at timestamptz, updated_at timestamptz)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
#variable_conflict use_column
DECLARE v_name text := btrim(COALESCE(p_display_name,'')); v_id uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members a WHERE a.user_id = auth.uid() AND a.role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF v_name = '' THEN RAISE EXCEPTION 'Tên không được để trống'; END IF;
  IF p_role NOT IN ('admin','member') THEN RAISE EXCEPTION 'Vai trò không hợp lệ: %', p_role; END IF;
  IF EXISTS (SELECT 1 FROM members x WHERE lower(btrim(x.display_name)) = lower(v_name)) THEN
    RAISE EXCEPTION 'Tên thành viên đã tồn tại';
  END IF;
  INSERT INTO members AS ins (display_name, role, is_active) VALUES (v_name, p_role::user_role, COALESCE(p_is_active, true))
  RETURNING ins.id INTO v_id;
  RETURN QUERY SELECT m.id, m.display_name, m.role::text, COALESCE(m.is_active,true), m.created_at, m.updated_at FROM members m WHERE m.id = v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_member(p_id uuid, p_display_name text, p_role text, p_is_active boolean)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_name text := btrim(COALESCE(p_display_name,'')); v_old_role text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF v_name = '' THEN RAISE EXCEPTION 'Tên không được để trống'; END IF;
  IF p_role NOT IN ('admin','member') THEN RAISE EXCEPTION 'Vai trò không hợp lệ: %', p_role; END IF;
  SELECT role::text INTO v_old_role FROM members WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy thành viên: %', p_id; END IF;
  IF EXISTS (SELECT 1 FROM members WHERE id <> p_id AND lower(btrim(display_name)) = lower(v_name)) THEN
    RAISE EXCEPTION 'Tên thành viên đã tồn tại';
  END IF;
  IF v_old_role = 'admin' AND p_role <> 'admin'
     AND NOT EXISTS (SELECT 1 FROM members WHERE id <> p_id AND role = 'admin') THEN
    RAISE EXCEPTION 'Không thể bỏ quyền admin cuối cùng';
  END IF;
  UPDATE members SET display_name = v_name, role = p_role::user_role, is_active = COALESCE(p_is_active, true), updated_at = now()
  WHERE id = p_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_member(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_role text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  SELECT role::text INTO v_role FROM members WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy thành viên: %', p_id; END IF;
  IF v_role = 'admin' AND NOT EXISTS (SELECT 1 FROM members WHERE id <> p_id AND role = 'admin') THEN
    RAISE EXCEPTION 'Không thể xoá admin cuối cùng';
  END IF;
  DELETE FROM members WHERE id = p_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_member_detail(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT CASE WHEN m.id IS NULL THEN NULL ELSE jsonb_build_object(
    'member_id', m.id,
    'display_name', m.display_name,
    'total_debt', COALESCE((
      SELECT sum(scs.final_amount - scs.paid_amount)
      FROM session_costs_snapshot scs JOIN sessions s ON s.id = scs.session_id
      WHERE scs.member_id = m.id AND scs.status <> 'paid' AND s.deleted_at IS NULL), 0),
    'sessions', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'snapshot_id', scs.id, 'session_id', scs.session_id, 'session_title', s.title,
        'start_time', s.start_time, 'final_amount', scs.final_amount, 'paid_amount', scs.paid_amount,
        'remaining_amount', scs.final_amount - scs.paid_amount, 'court_fee_amount', scs.court_fee_amount,
        'shuttle_fee_amount', scs.shuttle_fee_amount, 'extra_fee_amount', scs.extra_fee_amount,
        'status', scs.status, 'payment_code', scs.payment_code) ORDER BY s.start_time DESC NULLS LAST, scs.id)
      FROM session_costs_snapshot scs JOIN sessions s ON s.id = scs.session_id
      WHERE scs.member_id = m.id AND s.deleted_at IS NULL), '[]'::jsonb),
    'intervals', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('session_id', si.session_id, 'start_time', si.start_time, 'end_time', si.end_time)
                       ORDER BY si.start_time)
      FROM interval_presence ip JOIN session_intervals si ON si.id = ip.interval_id
      JOIN sessions s ON s.id = si.session_id AND s.deleted_at IS NULL
      WHERE ip.member_id = m.id AND ip.is_present
        AND EXISTS (SELECT 1 FROM session_costs_snapshot x WHERE x.member_id = m.id AND x.session_id = si.session_id)), '[]'::jsonb)
  ) END
  FROM (SELECT 1) one LEFT JOIN members m ON m.id = p_member_id;
$function$;

CREATE OR REPLACE FUNCTION public.list_member_debts(p_search text DEFAULT NULL, p_limit int DEFAULT 20, p_offset int DEFAULT 0)
 RETURNS TABLE(member_id uuid, display_name text, unpaid_session_count bigint, total_debt numeric, total_count bigint)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT v.member_id, v.display_name, v.unpaid_session_count, v.total_debt, count(*) OVER() AS total_count
  FROM view_member_debt_summary v
  WHERE p_search IS NULL OR btrim(p_search) = '' OR v.display_name ILIKE '%' || replace(replace(replace(btrim(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%'
  ORDER BY v.total_debt DESC, lower(v.display_name), v.member_id
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 20), 1), 100) OFFSET GREATEST(COALESCE(p_offset, 0), 0);
$function$;

CREATE OR REPLACE FUNCTION public.get_member_debt(p_member_id uuid)
 RETURNS TABLE(total_debt numeric, unpaid_session_count bigint)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT COALESCE(sum(scs.final_amount - scs.paid_amount), 0), count(scs.id)
  FROM session_costs_snapshot scs JOIN sessions s ON s.id = scs.session_id
  WHERE scs.member_id = p_member_id AND scs.status <> 'paid' AND s.deleted_at IS NULL;
$function$;

CREATE OR REPLACE FUNCTION public.list_unpaid_snapshots(p_member_ids uuid[])
 RETURNS TABLE(snapshot_id uuid, member_id uuid, member_name text, session_id uuid, session_title text, start_time timestamptz, final_amount numeric, paid_amount numeric, remaining_amount numeric)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT scs.id, scs.member_id, m.display_name, scs.session_id, s.title, s.start_time,
         scs.final_amount, scs.paid_amount, scs.final_amount - scs.paid_amount
  FROM session_costs_snapshot scs
  JOIN sessions s ON s.id = scs.session_id AND s.deleted_at IS NULL
  JOIN members m ON m.id = scs.member_id
  WHERE scs.member_id = ANY(COALESCE(p_member_ids, '{}')) AND scs.status <> 'paid'
    AND scs.final_amount - scs.paid_amount > 0
  ORDER BY s.start_time ASC NULLS LAST, scs.id;
$function$;

CREATE OR REPLACE FUNCTION public.get_snapshots_payment_status(p_snapshot_ids uuid[] DEFAULT NULL, p_payment_code text DEFAULT NULL)
 RETURNS TABLE(id uuid, paid_amount numeric, final_amount numeric, status text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT scs.id, scs.paid_amount, scs.final_amount, scs.status::text
  FROM session_costs_snapshot scs
  WHERE (p_snapshot_ids IS NOT NULL AND cardinality(p_snapshot_ids) > 0 AND scs.id = ANY(p_snapshot_ids))
     OR ((p_snapshot_ids IS NULL OR cardinality(p_snapshot_ids) = 0) AND p_payment_code IS NOT NULL AND scs.payment_code = p_payment_code);
$function$;

CREATE OR REPLACE FUNCTION public.is_admin_caller()
 RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin');
$function$;

CREATE OR REPLACE FUNCTION public.get_session_detail(p_session_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  v_sum record; v_usage jsonb; v_hide boolean;
BEGIN
  SELECT * INTO v_sum FROM view_session_summary WHERE id = p_session_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  v_hide := v_sum.status = 'open' AND NOT public.is_admin_caller();
  SELECT COALESCE(shuttle_usage, '[]'::jsonb) INTO v_usage FROM sessions WHERE id = p_session_id;

  RETURN jsonb_build_object(
    'costs_hidden', v_hide,
    'session', jsonb_build_object(
      'id', v_sum.id, 'title', v_sum.title, 'start_time', v_sum.start_time, 'end_time', v_sum.end_time,
      'session_date', v_sum.session_date, 'status', v_sum.status,
      'default_court_count', v_sum.default_court_count,
      'total_registrations', v_sum.total_registrations, 'total_intervals', v_sum.total_intervals,
      'price_per_hour', CASE WHEN v_hide THEN 0 ELSE v_sum.price_per_hour END,
      'court_fee_addon', CASE WHEN v_hide THEN 0 ELSE v_sum.court_fee_addon END,
      'total_court_cost', CASE WHEN v_hide THEN 0 ELSE v_sum.total_court_cost END,
      'shuttle_fee_total', CASE WHEN v_hide THEN 0 ELSE COALESCE(v_sum.shuttle_fee_total, 0) END,
      'total_extra_cost', CASE WHEN v_hide THEN 0 ELSE v_sum.total_extra_cost END,
      'total_collected', CASE WHEN v_hide THEN 0 ELSE v_sum.total_collected END,
      'shuttle_usage', CASE WHEN v_hide THEN '[]'::jsonb ELSE v_usage END),
    'intervals', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', si.id, 'session_id', si.session_id, 'idx', si.idx,
               'start_time', si.start_time, 'end_time', si.end_time, 'active_court_count', si.active_court_count,
               'court_cost', CASE WHEN v_hide THEN 0 ELSE si.court_cost END) ORDER BY si.idx)
      FROM session_intervals si WHERE si.session_id = p_session_id), '[]'::jsonb),
    'bookings', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', b.id, 'session_id', b.session_id, 'court_name', b.court_name,
               'start_time', b.start_time, 'end_time', b.end_time,
               'price_per_hour', CASE WHEN v_hide THEN 0 ELSE b.price_per_hour END)
               ORDER BY b.court_name, b.start_time)
      FROM session_court_bookings b WHERE b.session_id = p_session_id), '[]'::jsonb),
    'registrations', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', r.id, 'session_id', r.session_id, 'member_id', r.member_id,
               'member', jsonb_build_object('id', m.id, 'display_name', m.display_name, 'role', m.role::text,
                                            'is_active', COALESCE(m.is_active, true)))
               ORDER BY lower(m.display_name), r.id)
      FROM session_registrations r JOIN members m ON m.id = r.member_id WHERE r.session_id = p_session_id), '[]'::jsonb),
    'presence', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('member_id', ip.member_id, 'interval_id', ip.interval_id, 'is_present', ip.is_present))
      FROM interval_presence ip JOIN session_intervals si ON si.id = ip.interval_id
      WHERE si.session_id = p_session_id), '[]'::jsonb)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_session_costs(p_session_id uuid)
 RETURNS TABLE(member_id uuid, display_name text, final_total numeric, total_court_fee numeric, total_shuttle_fee numeric, total_extra_fee numeric, intervals_count integer)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF EXISTS (SELECT 1 FROM sessions s WHERE s.id = p_session_id AND s.status = 'open') AND NOT public.is_admin_caller() THEN
    RETURN;
  END IF;
  RETURN QUERY SELECT * FROM calculate_session_costs(p_session_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_session_snapshots(p_session_id uuid)
 RETURNS TABLE(id uuid, session_id uuid, member_id uuid, display_name text, final_amount numeric, paid_amount numeric, court_fee_amount numeric, shuttle_fee_amount numeric, extra_fee_amount numeric, status text, payment_code text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT scs.id, scs.session_id, scs.member_id, m.display_name, scs.final_amount, scs.paid_amount,
         scs.court_fee_amount, scs.shuttle_fee_amount, scs.extra_fee_amount, scs.status::text, scs.payment_code
  FROM session_costs_snapshot scs
  JOIN sessions s ON s.id = scs.session_id AND s.deleted_at IS NULL
  LEFT JOIN members m ON m.id = scs.member_id
  WHERE scs.session_id = p_session_id
  ORDER BY lower(m.display_name), scs.id;
$function$;

CREATE OR REPLACE FUNCTION public.set_member_presence(p_session_id uuid, p_member_id uuid, p_interval_ids uuid[], p_is_present boolean)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  IF NOT EXISTS (SELECT 1 FROM sessions WHERE id = p_session_id AND status = 'open' AND deleted_at IS NULL) THEN
    RAISE EXCEPTION 'Buổi không ở trạng thái mở';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM session_registrations WHERE session_id = p_session_id AND member_id = p_member_id) THEN
    RAISE EXCEPTION 'Thành viên này chưa đăng ký buổi';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_interval_ids) i WHERE NOT EXISTS
             (SELECT 1 FROM session_intervals si WHERE si.id = i AND si.session_id = p_session_id)) THEN
    RAISE EXCEPTION 'Khung giờ không thuộc buổi này';
  END IF;
  INSERT INTO interval_presence (interval_id, member_id, is_present)
  SELECT i, p_member_id, COALESCE(p_is_present, false) FROM unnest(p_interval_ids) i
  ON CONFLICT (interval_id, member_id) DO UPDATE SET is_present = EXCLUDED.is_present;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_session(p_session_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  UPDATE sessions SET status = 'cancelled' WHERE id = p_session_id AND status = 'open' AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chỉ huỷ được buổi đang mở'; END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.add_cash_payment_for_member(p_member_id uuid, p_amount numeric, p_note text DEFAULT 'Tiền mặt')
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    r RECORD;
    v_left NUMERIC;
    v_pay NUMERIC;
    v_allocated NUMERIC := 0;
    v_count INT := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
        RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
    END IF;
    IF p_member_id IS NULL THEN
        RAISE EXCEPTION 'p_member_id is required';
    END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'p_amount must be > 0';
    END IF;

    v_left := p_amount;

    FOR r IN
        SELECT scs.id, (scs.final_amount - scs.paid_amount) AS remaining
        FROM session_costs_snapshot scs
        JOIN sessions s ON s.id = scs.session_id AND s.deleted_at IS NULL
        WHERE scs.member_id = p_member_id AND scs.final_amount - scs.paid_amount > 0
        ORDER BY s.start_time ASC, scs.id ASC
        FOR UPDATE OF scs
    LOOP
        EXIT WHEN v_left <= 0;
        v_pay := LEAST(r.remaining, v_left);
        PERFORM add_manual_payment(r.id, v_pay, p_note);
        v_left := v_left - v_pay;
        v_allocated := v_allocated + v_pay;
        v_count := v_count + 1;
    END LOOP;

    RETURN jsonb_build_object('allocated', v_allocated, 'snapshots_paid', v_count, 'unallocated', v_left);
END;
$function$;





CREATE OR REPLACE FUNCTION public.list_shuttle_types()
 RETURNS SETOF shuttle_types
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT * FROM public.shuttle_types ORDER BY sort_order ASC, name ASC;
$function$;

CREATE OR REPLACE FUNCTION public.reorder_shuttle_types(p_ids uuid[])
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_ids IS NULL THEN RAISE EXCEPTION 'p_ids is required'; END IF;
  UPDATE shuttle_types t SET sort_order = o.ord - 1
  FROM unnest(p_ids) WITH ORDINALITY AS o(id, ord)
  WHERE t.id = o.id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.upsert_shuttle_type(p_id uuid, p_name text, p_tube_price numeric, p_per_tube integer, p_is_active boolean DEFAULT true)
 RETURNS shuttle_types
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE v_row public.shuttle_types;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_name IS NULL OR btrim(p_name) = '' THEN RAISE EXCEPTION 'Tên loại cầu không được để trống'; END IF;
  IF p_tube_price IS NULL OR p_tube_price < 0 THEN RAISE EXCEPTION 'Giá ống cầu không hợp lệ'; END IF;
  IF p_per_tube IS NULL OR p_per_tube <= 0 THEN RAISE EXCEPTION 'Số quả mỗi ống phải lớn hơn 0'; END IF;

  IF p_id IS NULL THEN
    INSERT INTO shuttle_types (name, tube_price, per_tube, is_active, sort_order)
    VALUES (btrim(p_name), p_tube_price, p_per_tube, COALESCE(p_is_active, true),
            COALESCE((SELECT max(sort_order) + 1 FROM shuttle_types), 0))
    RETURNING * INTO v_row;
  ELSE
    UPDATE shuttle_types
       SET name = btrim(p_name), tube_price = p_tube_price, per_tube = p_per_tube, is_active = COALESCE(p_is_active, is_active)
     WHERE id = p_id
    RETURNING * INTO v_row;
    IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy loại cầu: %', p_id; END IF;
  END IF;
  RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_app_settings()
 RETURNS jsonb
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
  SELECT COALESCE(jsonb_object_agg(key, value), '{}'::jsonb) FROM public.app_settings;
$function$;

CREATE OR REPLACE FUNCTION public.set_app_setting(p_key text, p_value text)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM members WHERE user_id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này';
  END IF;
  IF p_key IS NULL OR p_key NOT IN ('app_timezone') THEN
    RAISE EXCEPTION 'Cài đặt không hợp lệ: %', p_key;
  END IF;
  IF p_key = 'app_timezone' AND NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = p_value) THEN
    RAISE EXCEPTION 'Múi giờ không hợp lệ: %', p_value;
  END IF;
  INSERT INTO app_settings (key, value, updated_at) VALUES (p_key, p_value, now())
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now();
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_sessions(
  p_query text DEFAULT NULL,
  p_status text[] DEFAULT NULL,
  p_member_ids uuid[] DEFAULT NULL,
  p_from date DEFAULT NULL,
  p_to date DEFAULT NULL,
  p_sort text DEFAULT 'status',
  p_limit integer DEFAULT 18,
  p_offset integer DEFAULT 0,
  p_tz text DEFAULT 'Asia/Ho_Chi_Minh')
 RETURNS TABLE(id uuid, title text, start_time timestamptz, end_time timestamptz, session_date date, status text,
               total_registrations bigint, total_intervals bigint, status_rank integer, total_count bigint)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  v_query text := nullif(btrim(p_query), '');
  v_limit integer := greatest(1, least(coalesce(p_limit, 18), 100));
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_admin boolean := public.is_admin_caller();
  v_tz text := CASE WHEN EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = p_tz) THEN p_tz ELSE 'Asia/Ho_Chi_Minh' END;
  v_members uuid[] := CASE WHEN coalesce(array_length(p_member_ids, 1), 0) = 0 THEN NULL ELSE p_member_ids END;
BEGIN
  RETURN QUERY
  WITH base AS (
    SELECT s.id, s.title, s.start_time, s.end_time,
           (s.start_time AT TIME ZONE v_tz)::date AS local_date,
           s.status::text AS st,
           (SELECT count(*) FROM session_registrations r WHERE r.session_id = s.id) AS regs,
           (SELECT count(*) FROM session_intervals i WHERE i.session_id = s.id) AS ivs,
           CASE s.status WHEN 'open' THEN 0 WHEN 'waiting_for_payment' THEN 1 WHEN 'done' THEN 2 ELSE 3 END AS rnk
    FROM sessions s
    WHERE s.deleted_at IS NULL
      AND (v_admin OR s.status IN ('waiting_for_payment', 'done'))
      AND (p_status IS NULL OR coalesce(array_length(p_status, 1), 0) = 0 OR s.status::text = ANY (p_status))
      AND (v_query IS NULL OR lower(s.title) LIKE '%' || lower(v_query) || '%' OR similarity(lower(s.title), lower(v_query)) >= 0.2)
      AND (v_members IS NULL OR EXISTS (SELECT 1 FROM session_registrations r WHERE r.session_id = s.id AND r.member_id = ANY (v_members)))
  ), dated AS (
    SELECT * FROM base b
    WHERE (p_from IS NULL OR b.local_date >= p_from) AND (p_to IS NULL OR b.local_date <= p_to)
  )
  SELECT d.id, d.title, d.start_time, d.end_time, d.local_date, d.st, d.regs, d.ivs, d.rnk, count(*) OVER () AS total_count
  FROM dated d
  ORDER BY
    CASE WHEN p_sort = 'status' OR p_sort IS NULL THEN d.rnk END ASC,
    CASE WHEN p_sort = 'oldest' THEN d.start_time END ASC NULLS LAST,
    CASE WHEN p_sort = 'registrations' THEN d.regs END DESC,
    d.start_time DESC NULLS LAST, d.id DESC
  LIMIT v_limit OFFSET v_offset;
END;
$function$;

-- added 2026-12-09n: unmatched bank transfers (admin only)
CREATE OR REPLACE FUNCTION public.count_unmatched_payments()
 RETURNS integer
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  RETURN (SELECT count(*)::int FROM unmatched_payments WHERE status = 'open');
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_unmatched_payments(p_status text DEFAULT 'open')
 RETURNS TABLE(id uuid, amount numeric, content text, reason text, code text, status text, created_at timestamptz,
               resolved_at timestamptz, assigned_member_name text)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  RETURN QUERY
  SELECT u.id, u.amount, u.content, u.reason, u.code, u.status, u.created_at, u.resolved_at, m.display_name
  FROM unmatched_payments u
  LEFT JOIN session_costs_snapshot s ON s.id = u.assigned_snapshot_id
  LEFT JOIN members m ON m.id = s.member_id
  WHERE (p_status IS NULL OR u.status = p_status)
  ORDER BY u.created_at DESC
  LIMIT 200;
END;
$function$;

-- Outstanding debts the admin can assign a transfer to. Exact-amount and name-in-content matches come first.
CREATE OR REPLACE FUNCTION public.list_unmatched_candidates(p_id uuid)
 RETURNS TABLE(snapshot_id uuid, member_name text, session_title text, session_start timestamptz, remaining numeric,
               payment_code text, exact_amount boolean, name_hint boolean)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  v_amount numeric;
  v_content text;
  v_norm text;
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  SELECT u.amount, u.content INTO v_amount, v_content FROM unmatched_payments u WHERE u.id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy giao dịch: %', p_id; END IF;
  v_norm := lower(translate(COALESCE(v_content, ''), 'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ', 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'));
  RETURN QUERY
  SELECT * FROM (
    SELECT s.id, m.display_name, se.title, se.start_time,
           (s.final_amount - COALESCE(s.paid_amount, 0)) AS remaining,
           s.payment_code,
           ((s.final_amount - COALESCE(s.paid_amount, 0)) = v_amount) AS exact_amount,
           EXISTS (
             SELECT 1
             FROM unnest(string_to_array(lower(translate(m.display_name, 'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ', 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd')), ' ')) w
             WHERE length(w) >= 3 AND position(w IN v_norm) > 0
           ) AS name_hint
    FROM session_costs_snapshot s
    JOIN members m ON m.id = s.member_id
    JOIN sessions se ON se.id = s.session_id
    WHERE s.status <> 'paid' AND (s.final_amount - COALESCE(s.paid_amount, 0)) > 0
  ) c
  ORDER BY c.exact_amount DESC, c.name_hint DESC, c.start_time DESC
  LIMIT 100;
END;
$function$;

-- Assign an open transfer to a debt. Same bookkeeping as the webhook for a transfer: the payment row keeps the bank's
-- transaction_id, status turns 'paid' within the same 1000đ tolerance check_qr_status uses.
CREATE OR REPLACE FUNCTION public.assign_unmatched_payment(p_id uuid, p_snapshot_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
DECLARE
  u unmatched_payments%ROWTYPE;
  v_final numeric;
  v_paid numeric;
  v_new_paid numeric;
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  SELECT * INTO u FROM unmatched_payments WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy giao dịch: %', p_id; END IF;
  IF u.status <> 'open' THEN RAISE EXCEPTION 'Giao dịch đã được xử lý'; END IF;

  SELECT final_amount, COALESCE(paid_amount, 0) INTO v_final, v_paid
  FROM session_costs_snapshot WHERE id = p_snapshot_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Không tìm thấy khoản nợ: %', p_snapshot_id; END IF;

  INSERT INTO session_payments (snapshot_id, amount, transaction_id, raw_content, payment_method, note)
  VALUES (p_snapshot_id, u.amount, u.transaction_id, u.content, 'transfer', 'Gán thủ công (không khớp mã)');

  v_new_paid := v_paid + u.amount;
  UPDATE session_costs_snapshot
  SET paid_amount = v_new_paid,
      status = CASE WHEN v_new_paid >= v_final - 1000 THEN 'paid'::public.payment_status ELSE 'partial'::public.payment_status END
  WHERE id = p_snapshot_id;

  UPDATE unmatched_payments SET status = 'assigned', assigned_snapshot_id = p_snapshot_id, resolved_at = now() WHERE id = p_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.dismiss_unmatched_payment(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public.is_admin_caller() THEN RAISE EXCEPTION 'Chỉ admin được thực hiện thao tác này'; END IF;
  UPDATE unmatched_payments SET status = 'dismissed', resolved_at = now() WHERE id = p_id AND status = 'open';
  IF NOT FOUND THEN RAISE EXCEPTION 'Giao dịch không còn ở trạng thái chờ xử lý'; END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_group_payment_for_members(p_member_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = public, pg_temp
AS $function$
DECLARE
    v_ids UUID[];
    v_members JSONB;
    v_payment JSONB;
BEGIN
    -- Housekeeping: codes are only used for a day, so rows that expired over a week ago are dropped here.
    -- Keeps the table small without a cron job (it grows by one row per set of members per day at most).
    DELETE FROM public.group_payment_requests WHERE expires_at < now() - interval '7 days';

    SELECT array_agg(snapshot_id ORDER BY start_time, snapshot_id)
    INTO v_ids
    FROM public.list_unpaid_snapshots(p_member_ids);

    IF v_ids IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', name, 'amount', amount) ORDER BY name), '[]'::jsonb)
    INTO v_members
    FROM (
        SELECT COALESCE(NULLIF(member_name, ''), 'Unknown') AS name, SUM(remaining_amount) AS amount
        FROM public.list_unpaid_snapshots(p_member_ids)
        GROUP BY member_id, member_name
    ) g;

    v_payment := public.create_group_payment(v_ids);

    RETURN v_payment || jsonb_build_object('snapshot_ids', to_jsonb(v_ids), 'members', v_members);
END;
$function$;
