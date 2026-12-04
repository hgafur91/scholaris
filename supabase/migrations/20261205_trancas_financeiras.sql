-- Scholaris — trancas financeiras (relatório financeiro, pontos 1 e 3). Igual nas duas escolas.
--  1) Pagamento CONFIRMADO: só o director ou o gestor o alteram ou estornam.
--     Excepção: atribuir o nº de recibo (recibo_num vazio → número), que a secretaria faz ao emitir.
--  3) Mês FECHADO (escolas.config.mesesFechados, chaves «AAAA-M»): ninguém regista, altera ou
--     apaga pagamentos ou despesas desse mês. Para corrigir, a direcção reabre o mês.
--     Só o director ou o gestor mudam a lista de meses fechados (a secretaria grava a config
--     inteira; o gatilho repõe a lista anterior em vez de recusar a gravação).
-- Chamadas sem utilizador (chave de serviço, auth.uid() nulo) passam, como nas outras trancas.

begin;

-- ── Mês fechado? ──
create or replace function public.mes_fechado(p_escola text, p_ano int, p_mes int)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select (e.config -> 'mesesFechados') ? (p_ano::text || '-' || p_mes::text)
      from public.escolas e where e.id::text = p_escola
  ), false)
$$;

-- ── Ano e mês de uma linha de pagamentos ou despesas ──
create or replace function public.fin_ano_mes(p_tabela text, j jsonb, out ano int, out mes int)
language plpgsql stable security definer set search_path = public as $$
declare d text;
begin
  d := case when p_tabela = 'pagamentos' then j->>'data_pag' else j->>'data_desp' end;
  if d ~ '^\d{4}-\d{2}' then
    ano := substr(d,1,4)::int; mes := substr(d,6,2)::int; return;
  end if;
  if p_tabela = 'despesas' and (j->>'mes') ~ '^\d+$' then
    mes := (j->>'mes')::int;
    ano := coalesce(nullif(j->>'ano','')::int,
                    (select nullif(e.config->>'anoLectivo','')::int from public.escolas e where e.id::text = j->>'escola_id'));
  end if;
end $$;

-- ── Tranca do mês fechado (pagamentos e despesas) ──
create or replace function public.fin_tranca_mes()
returns trigger language plpgsql security definer set search_path = public as $$
declare jo jsonb; jn jsonb; j jsonb; am record;
begin
  if auth.uid() is null then return coalesce(new, old); end if;
  if tg_op <> 'INSERT' then jo := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then jn := to_jsonb(new); end if;
  /* atribuir o nº de recibo não mexe nas contas do mês */
  if tg_op = 'UPDATE' and tg_table_name = 'pagamentos'
     and (jn - 'recibo_num') = (jo - 'recibo_num') and (jo->>'recibo_num') is null then
    return new;
  end if;
  foreach j in array array_remove(array[jo, jn], null) loop
    select * into am from public.fin_ano_mes(tg_table_name, j);
    if am.ano is not null and am.mes is not null and public.mes_fechado(j->>'escola_id', am.ano, am.mes) then
      raise exception 'O mês %/% está fechado. Peça ao director ou ao gestor para o reabrir.', am.mes, am.ano
        using errcode = 'P0001';
    end if;
  end loop;
  return coalesce(new, old);
end $$;

drop trigger if exists trg_fin_tranca_mes on public.pagamentos;
create trigger trg_fin_tranca_mes before insert or update or delete on public.pagamentos
  for each row execute function public.fin_tranca_mes();
drop trigger if exists trg_fin_tranca_mes on public.despesas;
create trigger trg_fin_tranca_mes before insert or update or delete on public.despesas
  for each row execute function public.fin_tranca_mes();

-- ── Pagamento confirmado: só a direcção altera ──
create or replace function public.pagamento_confirmado_tranca()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.sou_gestor_dir() then return new; end if;
  if old.estado = 'confirmado' then
    if (to_jsonb(new) - 'recibo_num') = (to_jsonb(old) - 'recibo_num') and old.recibo_num is null then
      return new;
    end if;
    raise exception 'Este pagamento já está confirmado: só o director ou o gestor o podem alterar ou estornar.'
      using errcode = 'P0001';
  end if;
  return new;
end $$;

drop trigger if exists trg_pagamento_confirmado on public.pagamentos;
create trigger trg_pagamento_confirmado before update on public.pagamentos
  for each row execute function public.pagamento_confirmado_tranca();

-- ── Só a direcção muda a lista de meses fechados ──
create or replace function public.escolas_meses_fechados_tranca()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.sou_gestor_dir() then return new; end if;
  if (new.config -> 'mesesFechados') is distinct from (old.config -> 'mesesFechados') then
    new.config := jsonb_set(coalesce(new.config, '{}'::jsonb), '{mesesFechados}',
                            coalesce(old.config -> 'mesesFechados', '[]'::jsonb), true);
  end if;
  return new;
end $$;

drop trigger if exists trg_escolas_meses_fechados on public.escolas;
create trigger trg_escolas_meses_fechados before update on public.escolas
  for each row execute function public.escolas_meses_fechados_tranca();

commit;
