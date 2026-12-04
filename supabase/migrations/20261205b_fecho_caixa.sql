-- Scholaris — fecho de caixa diário (igual nas duas escolas)
-- Um registo por escola e por dia: totais por meio de pagamento e por tipo, o total do POS
-- no sistema, o total do talão de fecho do terminal e a diferença (a escola não recebe numerário). Depois de fechado não se altera;
-- só o director ou o gestor o reabrem (apagam), e fica na auditoria.

begin;

create table if not exists public.caixa_fechos (
  id                 uuid primary key default gen_random_uuid(),
  escola_id          uuid not null references public.escolas(id) on delete cascade,
  dia                date not null,
  totais             jsonb not null default '{}'::jsonb,
  pos_sistema        numeric not null default 0,
  pos_talao          numeric not null default 0,
  diferenca          numeric not null default 0,
  obs                text,
  fechado_por        text,
  fechado_por_id     uuid default auth.uid(),
  fechado_em         timestamptz not null default now(),
  unique (escola_id, dia)
);

create index if not exists idx_caixa_fechos_escola_dia on public.caixa_fechos(escola_id, dia desc);

alter table public.caixa_fechos enable row level security;

drop policy if exists caixa_fechos_ler on public.caixa_fechos;
create policy caixa_fechos_ler on public.caixa_fechos for select to authenticated
  using ( escola_id = public.minha_escola() and public.sou_admin() );

drop policy if exists caixa_fechos_criar on public.caixa_fechos;
create policy caixa_fechos_criar on public.caixa_fechos for insert to authenticated
  with check ( escola_id = public.minha_escola() and public.sou_admin() and fechado_por_id = auth.uid() );

drop policy if exists caixa_fechos_reabrir on public.caixa_fechos;
create policy caixa_fechos_reabrir on public.caixa_fechos for delete to authenticated
  using ( escola_id = public.minha_escola() and public.sou_gestor_dir() );
-- sem política de UPDATE: um fecho não se altera, reabre-se.

drop policy if exists portaria_nada on public.caixa_fechos;
create policy portaria_nada on public.caixa_fechos as restrictive for all
  using ( not (select public.sou_portaria()) ) with check ( not (select public.sou_portaria()) );

-- Auditoria: quem fechou e quem reabriu
create or replace function public.caixa_fechos_auditoria()
returns trigger language plpgsql security definer set search_path = public as $$
declare r public.caixa_fechos;
begin
  r := coalesce(new, old);
  begin
    insert into public.auditoria(escola_id, utilizador, role, accao, entidade, detalhe, session_id)
    values (r.escola_id,
            coalesce((select to_jsonb(p)->>'nome' from public.perfis p where p.id = auth.uid()), r.fechado_por),
            (select p.perfil::text from public.perfis p where p.id = auth.uid()),
            case when tg_op = 'INSERT' then 'CAIXA_FECHADA' else 'CAIXA_REABERTA' end,
            'Caixa de ' || to_char(r.dia, 'DD/MM/YYYY'),
            'POS: sistema ' || r.pos_sistema || ' · talão ' || r.pos_talao || ' · diferença ' || r.diferenca
              || coalesce(' · ' || r.obs, ''),
            'servidor');
  exception when others then null;   -- a auditoria nunca impede o fecho
  end;
  return r;
end $$;

drop trigger if exists trg_caixa_fechos_auditoria on public.caixa_fechos;
create trigger trg_caixa_fechos_auditoria after insert or delete on public.caixa_fechos
  for each row execute function public.caixa_fechos_auditoria();

-- Preços dos serviços (config.servicos): só o director ou o gestor os mudam.
-- Alarga a tranca dos meses fechados: a secretaria grava a config inteira; repõe-se o valor anterior.
create or replace function public.escolas_meses_fechados_tranca()
returns trigger language plpgsql security definer set search_path = public as $f$
begin
  if auth.uid() is null or public.sou_gestor_dir() then return new; end if;
  if (new.config -> 'mesesFechados') is distinct from (old.config -> 'mesesFechados') then
    new.config := jsonb_set(coalesce(new.config, '{}'::jsonb), '{mesesFechados}',
                            coalesce(old.config -> 'mesesFechados', '[]'::jsonb), true);
  end if;
  if (new.config -> 'servicos') is distinct from (old.config -> 'servicos') then
    if old.config ? 'servicos' then
      new.config := jsonb_set(new.config, '{servicos}', old.config -> 'servicos', true);
    else
      new.config := new.config - 'servicos';
    end if;
  end if;
  return new;
end $f$;

commit;

notify pgrst, 'reload schema';
