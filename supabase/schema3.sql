-- 옷짝꿍 · 주문조회에 입금자명 추가
-- 손님이 주문조회를 할 때 "입금자명: ○○○" 을 보여주려면 이 값이 필요합니다.
-- schema.sql 의 track_order 를 이 내용으로 바꿉니다. 여러 번 실행해도 안전합니다.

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

revoke all on function public.track_order(text,text) from public;
grant execute on function public.track_order(text,text) to anon, authenticated;
