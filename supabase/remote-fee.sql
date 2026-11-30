-- 옷짝꿍 · 제주·도서산간 추가 배송비
--
-- 판매 설정에서 금액을 정하고, 손님이 주문서에서 '제주·도서산간' 을 고르면
-- 그 금액이 합계에 더해집니다. 무료배송 기준을 넘겨도 이 비용은 따로 붙습니다
-- (택배사가 실제로 더 받는 돈이라서요). 금액을 0 으로 두면 선택 칸이 사라집니다.
--
-- ⚠ 이 파일에는 drop 구문이 있어 Run 을 누르면 "Potential issue detected /
--   destructive operations" 창이 뜹니다. 그 창의 Run query 를 눌러야 실행됩니다.
--   여러 번 실행해도 안전합니다.

-- 1) 설정에 금액 칸, 주문서에 실제로 받은 금액 칸
alter table public.config add column if not exists remote int not null default 7000;
alter table public.orders add column if not exists remote int not null default 0;

-- 2) 주문 함수. 인자가 하나 늘어나므로 옛 함수를 먼저 내립니다.
drop function if exists public.place_order(text, text, text, text, text, jsonb);
drop function if exists public.place_order(text, text, text, text, text, jsonb, boolean);
create function public.place_order(
  p_name  text,
  p_phone text,
  p_addr  text,
  p_payer text,
  p_memo  text,
  p_lines jsonb,  -- [{"pid":"p1","size":"M","qty":2}, ...]
  p_remote boolean default false   -- 제주·도서산간이면 true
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
  if coalesce(p_remote, false) then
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

-- 3) 주문조회에도 금액이 보이도록
create or replace function public.track_order(p_id text, p_last4 text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_o public.orders%rowtype;
begin
  p_id    := upper(btrim(coalesce(p_id, '')));
  p_last4 := regexp_replace(coalesce(p_last4, ''), '[^0-9]', '', 'g');

  if p_last4 !~ '^[0-9]{4}$' then
    return null;
  end if;

  select * into v_o
    from public.orders
   where id = p_id and right(phone, 4) = p_last4;

  if not found then
    return null;
  end if;

  return jsonb_build_object(
    'id', v_o.id,
    'name', v_o.name,
    'payer', v_o.payer,
    'addr', v_o.addr,
    'sub', v_o.sub,
    'ship', v_o.ship,
    'remote', v_o.remote,
    'total', v_o.total,
    'status', v_o.status,
    'track', v_o.track,
    'ts', v_o.created_at,
    'due', v_o.due,
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'no', l.no, 'name', l.name, 'size', l.size, 'qty', l.qty, 'price', l.price)
               order by l.id)
        from public.order_lines l where l.order_id = v_o.id), '[]'::jsonb)
  );
end;
$fn$;

-- 4) 권한 (함수를 새로 만들었으므로 다시 줍니다)
revoke all on function public.place_order(text, text, text, text, text, jsonb, boolean) from public;
grant execute on function public.place_order(text, text, text, text, text, jsonb, boolean) to anon, authenticated;
revoke all on function public.track_order(text, text) from public;
grant execute on function public.track_order(text, text) to anon, authenticated;
