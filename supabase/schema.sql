-- 옷짝꿍 · Supabase 스키마
-- Supabase 대시보드 > SQL Editor 에 통째로 붙여넣고 Run 하세요.
-- 여러 번 실행해도 안전합니다.

-- ───────────────────────── 테이블 ─────────────────────────

create table if not exists public.products (
  id          text primary key,
  no          int  not null,
  name        text not null,
  price       int  not null check (price >= 0),
  kind        text not null check (kind in ('top','knit','outer','pants','skirt','dress')),
  color       text not null,
  cname       text not null,
  imgs        text[] not null default '{}',
  on_sale     boolean not null default true,
  created_at  timestamptz not null default now()
);

-- 사이즈별 재고. 재고는 반드시 여기서만 관리합니다.
create table if not exists public.variants (
  product_id  text not null references public.products(id) on delete cascade,
  size        text not null check (size in ('S','M','L','XL','XXL','FREE')),
  stock       int  not null default 0 check (stock >= 0),
  primary key (product_id, size)
);

-- 배송비·무통장 정보 (한 줄만 존재)
create table if not exists public.config (
  id    boolean primary key default true check (id),
  ship  int  not null default 4000,
  free  int  not null default 100000,
  hours int  not null default 24,
  remote int  not null default 7000,   -- 제주·도서산간 추가 배송비
  bank  text not null default ''
);

insert into public.config (id) values (true) on conflict (id) do nothing;

create table if not exists public.orders (
  id          text primary key,
  name        text not null,
  phone       text not null,
  addr        text not null,
  payer       text not null default '',
  memo        text not null default '',
  sub         int  not null,
  ship        int  not null,
  remote      int  not null default 0,
  total       int  not null,
  status      text not null default '입금대기'
                check (status in ('입금대기','입금확인','배송준비','발송완료','취소')),
  track       text not null default '',
  created_at  timestamptz not null default now(),
  due         timestamptz not null
);

create table if not exists public.order_lines (
  id          bigserial primary key,
  order_id    text not null references public.orders(id) on delete cascade,
  product_id  text not null,
  no          int  not null,
  name        text not null,
  size        text not null,
  qty         int  not null check (qty > 0),
  price       int  not null check (price >= 0)
);

create index if not exists order_lines_order_idx on public.order_lines(order_id);
create index if not exists orders_created_idx    on public.orders(created_at desc);

-- ───────────────────────── 보안 (RLS) ─────────────────────────
-- 손님(anon)은 상품과 재고만 읽을 수 있습니다.
-- 주문 정보에는 이름·연락처·주소가 들어 있으므로 손님은 조회할 수 없고,
-- 아래 두 함수(place_order / track_order)를 통해서만 주문을 넣고 자기 주문만 봅니다.
-- 관리자는 Supabase 로그인(authenticated)으로 전부 읽고 씁니다.

alter table public.products    enable row level security;
alter table public.variants    enable row level security;
alter table public.config      enable row level security;
alter table public.orders      enable row level security;
alter table public.order_lines enable row level security;

drop policy if exists products_read   on public.products;
drop policy if exists products_admin  on public.products;
drop policy if exists variants_read   on public.variants;
drop policy if exists variants_admin  on public.variants;
drop policy if exists config_read     on public.config;
drop policy if exists config_admin    on public.config;
drop policy if exists orders_admin    on public.orders;
drop policy if exists lines_admin     on public.order_lines;

create policy products_read  on public.products    for select to anon, authenticated using (true);
create policy products_admin on public.products    for all    to authenticated using (true) with check (true);

create policy variants_read  on public.variants    for select to anon, authenticated using (true);
create policy variants_admin on public.variants    for all    to authenticated using (true) with check (true);

create policy config_read    on public.config      for select to anon, authenticated using (true);
create policy config_admin   on public.config      for all    to authenticated using (true) with check (true);

-- 주문 테이블에는 anon 정책을 만들지 않습니다 (= 손님은 직접 읽지도 쓰지도 못함)
create policy orders_admin   on public.orders      for all    to authenticated using (true) with check (true);
create policy lines_admin    on public.order_lines for all    to authenticated using (true) with check (true);

-- ───────────────────────── 테이블 권한 ─────────────────────────
-- 프로젝트의 "Grant API access to new tables automatically" 를 꺼 둔 채로도
-- 동작하도록 필요한 권한만 직접 줍니다. 실제 접근 제한은 위의 RLS가 합니다.

grant usage on schema public to anon, authenticated;

grant select on public.products, public.variants, public.config to anon, authenticated;

grant insert, update, delete on public.products, public.variants to authenticated;
grant update on public.config to authenticated;
grant select, insert, update, delete on public.orders, public.order_lines to authenticated;
grant usage, select on sequence public.order_lines_id_seq to authenticated;

-- 손님(anon)에게는 orders / order_lines 권한을 주지 않습니다.
-- 주문 넣기와 조회는 아래 두 함수로만 할 수 있습니다.

-- ───────────────────────── 주문 넣기 ─────────────────────────
-- 재고를 원자적으로 차감합니다. 두 사람이 마지막 한 장을 동시에 주문해도
-- 한 명만 성공하고 재고는 음수로 내려가지 않습니다.
-- 가격은 클라이언트가 보낸 값을 믿지 않고 항상 DB의 products.price를 씁니다.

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
  -- 판정 글자를 바꾸면 index.html 의 FAR_RE 도 같이 바꿔야 합니다.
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

-- ───────────────────────── 내 주문 조회 ─────────────────────────
-- 주문번호 + 연락처 뒤 4자리를 둘 다 맞춰야 자기 주문 하나만 돌려줍니다.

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

-- ───────────────────────── 함수 실행 권한 ─────────────────────────
-- 손님은 이 두 함수만 호출할 수 있습니다.

revoke all on function public.place_order(text,text,text,text,text,jsonb,boolean) from public;
revoke all on function public.track_order(text,text)                      from public;
grant execute on function public.place_order(text,text,text,text,text,jsonb,boolean) to anon, authenticated;
grant execute on function public.track_order(text,text)                      to anon, authenticated;

-- ───────────────────────── 실시간 반영 ─────────────────────────
-- 재고와 상품이 바뀌면 열려 있는 모든 손님 화면에 즉시 밀어 줍니다.

do $do$
begin
  begin
    alter publication supabase_realtime add table public.variants;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.products;
  exception when duplicate_object then null;
  end;
end
$do$;
