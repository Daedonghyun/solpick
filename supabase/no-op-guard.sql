-- 옷짝꿍 · 헛쓰기 차단 (무한 루프 안전장치)
--
-- 왜 필요한가
--   페이지가 "바뀐 것이 없는데도" 같은 값을 다시 저장하면, 그 저장이 실시간
--   이벤트를 일으켜 화면을 다시 그리고, 다시 그리면서 또 저장하는 고리가 생깁니다.
--   2026-11-27 에 실제로 이 고리가 생겨 관리자가 로그인해 있는 동안 데이터베이스에
--   초당 한두 번씩 쓰기가 계속 갔습니다. 페이지 쪽은 고쳤지만, 브라우저에 옛 코드가
--   캐시돼 있으면 그 페이지는 계속 고리를 돕니다.
--
-- 무엇을 하는가
--   값이 하나도 달라지지 않은 UPDATE 는 아예 기록하지 않습니다(NULL 반환).
--   기록이 없으면 실시간 이벤트도 없고, 고리는 그 자리에서 끊깁니다.
--   값이 실제로 달라진 UPDATE 는 그대로 통과하므로 정상 동작에는 영향이 없습니다.
--
-- 안전한가
--   예. 쓰기를 막는 것이 아니라 "아무것도 바꾸지 않는 쓰기"만 건너뜁니다.
--   여러 번 실행해도 됩니다.
--
-- ⚠ 이 파일에는 drop 구문이 있어 Run 을 누르면
--   "Potential issue detected / destructive operations" 창이 뜹니다.
--   그 창의 Run query 를 눌러야 실제로 실행됩니다.

create or replace function public.skip_noop_update()
returns trigger
language plpgsql
as $fn$
begin
  if new is not distinct from old then
    return null;   -- 달라진 게 없으면 기록하지 않습니다
  end if;
  return new;
end;
$fn$;

drop trigger if exists products_skip_noop on public.products;
create trigger products_skip_noop
  before update on public.products
  for each row execute function public.skip_noop_update();

drop trigger if exists variants_skip_noop on public.variants;
create trigger variants_skip_noop
  before update on public.variants
  for each row execute function public.skip_noop_update();

drop trigger if exists config_skip_noop on public.config;
create trigger config_skip_noop
  before update on public.config
  for each row execute function public.skip_noop_update();
