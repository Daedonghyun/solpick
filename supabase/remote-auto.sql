-- 옷짝꿍 · 제주·도서산간 자동 판정
--
-- 지금까지는 손님이 주문서의 체크 칸을 직접 켜야 추가 배송비가 붙었습니다.
-- 체크를 깜빡하거나 일부러 끄면 7,000원이 빠진 채로 주문이 들어오고,
-- 관리자 화면에서는 상태·운송장만 고칠 수 있어 금액을 되돌릴 수 없었습니다.
--
-- 그래서 주소를 여기서 한 번 더 봅니다. 화면에서도 같은 글자를 보고 칸을
-- 자동으로 켜 주지만, 화면은 손님이 고칠 수 있으니 마지막 판단은 DB가 합니다.
--
-- 판정하는 글자: 제주 · 서귀포 · 울릉
--   ⚠ 이 글자를 바꾸면 index.html 의 FAR_RE 도 같이 바꿔야 합니다.
--      둘이 다르면 화면에 보이는 합계와 실제 청구액이 어긋납니다.
--
-- 함수 이름과 인자가 그대로이므로 drop 이 없습니다. Run 만 누르면 됩니다.
-- 여러 번 실행해도 안전합니다.

create or replace function public.place_order(
  p_name  text,
  p_phone text,
  p_addr  text,
  p_payer text,
  p_memo  text,
  p_lines jsonb,  -- [{"pid":"p1","size":"M","qty":2}, ...]
  p_remote boolean default false   -- 손님이 체크 칸을 켰으면 true
) returns text
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_cfg    public.config%rowtype;
  v_line   jsonb;
  v_pid    text;
  v_size   text;
  v_qty    int;
  v_prod   public.products%rowtype;
  v_sub    int := 0;
  v_ship   int;
  v_remote int := 0;
  v_id     text;
  v_seq    int;
  v_day    text;
  v_count  int;
begin
  -- 입력 검증
  p_name  := btrim(coalesce(p_name,  ''));
  p_phone := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  p_addr  := btrim(coalesce(p_addr,  ''));
  p_payer := btrim(coalesce(p_payer, ''));
  p_memo  := left(btrim(coalesce(p_memo, '')), 300);

  if length(p_name) = 0 or length(p_name) > 40 then
    raise exception '받는 분 이름을 확인해 주세요';
  end if;
  if p_phone !~ '^0[0-9]{9,10}$' then
    raise exception '연락처를 숫자로 정확히 입력해 주세요';
  end if;
  if length(p_addr) < 5 or length(p_addr) > 200 then
    raise exception '배송지 주소를 확인해 주세요';
  end if;
  if p_payer = '' then p_payer := p_name; end if;

  if p_lines is null or jsonb_typeof(p_lines) <> 'array' then
    raise exception '장바구니를 확인해 주세요';
  end if;
  v_count := jsonb_array_length(p_lines);
  if v_count = 0 then
    raise exception '장바구니가 비어 있어요';
  end if;
  if v_count > 30 then
    raise exception '한 번에 주문할 수 있는 상품 종류를 넘었어요';
  end if;

  select * into v_cfg from public.config where id;

  -- 재고 차감 (줄마다 잠금 + 조건부 update)
  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_pid  := v_line->>'pid';
    v_size := v_line->>'size';
    v_qty  := coalesce((v_line->>'qty')::int, 0);

    if v_qty <= 0 or v_qty > 20 then
      raise exception '수량을 확인해 주세요';
    end if;

    select * into v_prod from public.products where id = v_pid and on_sale;
    if not found then
      raise exception '판매하지 않는 상품이 담겨 있어요';
    end if;

    update public.variants
       set stock = stock - v_qty
     where product_id = v_pid
       and size = v_size
       and stock >= v_qty;

    if not found then
      raise exception '%(%) 재고가 부족해요. 장바구니를 다시 확인해 주세요', v_prod.name, v_size;
    end if;

    v_sub := v_sub + v_prod.price * v_qty;
  end loop;

  v_ship := case when v_sub >= v_cfg.free then 0 else v_cfg.ship end;

  -- 제주·도서산간 추가비. 무료배송이 적용돼도 이 비용은 따로 듭니다.
  -- 손님이 체크했거나, 주소에 지역 이름이 보이면 붙입니다.
  -- 화면에서 체크를 꺼도 주소가 제주면 여기서 붙습니다.
  if coalesce(p_remote, false) or p_addr ~ '제주|서귀포|울릉' then
    v_remote := greatest(0, coalesce(v_cfg.remote, 0));
  end if;

  -- 주문번호: OJ + YYMMDD + -NNN (한국 시간 기준)
  v_day := to_char(now() at time zone 'Asia/Seoul', 'YYMMDD');
  select coalesce(max(nullif(regexp_replace(id, '^OJ[0-9]{6}-', ''), '')::int), 0) + 1
    into v_seq
    from public.orders
   where id like 'OJ' || v_day || '-%';
  v_id := 'OJ' || v_day || '-' || lpad(v_seq::text, 3, '0');

  insert into public.orders (id, name, phone, addr, payer, memo, sub, ship, remote, total, due)
  values (v_id, p_name, p_phone, p_addr, p_payer, p_memo, v_sub, v_ship, v_remote,
          v_sub + v_ship + v_remote,
          now() + make_interval(hours => v_cfg.hours));

  -- 주문 줄은 DB의 가격·상품명을 그대로 박아 둡니다 (나중에 값이 바뀌어도 영수증은 그대로)
  insert into public.order_lines (order_id, product_id, no, name, size, qty, price)
  select v_id, p.id, p.no, p.name, l->>'size', (l->>'qty')::int, p.price
    from jsonb_array_elements(p_lines) l
    join public.products p on p.id = l->>'pid';

  return v_id;
end;
$fn$;
