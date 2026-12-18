-- ═══ Acordos / perdões de multa numa tabela própria ═══
-- Antes viviam em escolas.config.multaAcordos: cada sessão tinha a sua cópia e
-- qualquer gravação da configuração (ex.: nº de recibo ao registar um pagamento)
-- reescrevia-a inteira — o perdão dado pelo gestor desaparecia para a secretaria.
-- · Ler: pessoal da escola.  · Gravar/anular: gestor, director, gestor-financeiro.
-- · Liquidar (ao registar o pagamento): também a secretaria.

create table if not exists public.multa_acordos (
  id             uuid primary key default gen_random_uuid(),
  escola_id      uuid not null references public.escolas(id) on delete cascade,
  aluno_id       uuid not null references public.alunos(id) on delete cascade,
  valor_original numeric(12,2) not null default 0 check (valor_original >= 0),
  valor_aprovado numeric(12,2) not null default 0 check (valor_aprovado >= 0),
  motivo         text,
  estado         text not null default 'pendente' check (estado in ('pendente','liquidado','anulado')),
  por            text,
  em             timestamptz not null default now(),
  pagamento_id   text,
  liquidado_por  text,
  liquidado_em   timestamptz,
  anulado_por    text,
  anulado_em     timestamptz
);
create unique index if not exists multa_acordos_um_pendente on public.multa_acordos (escola_id, aluno_id) where estado = 'pendente';
create index if not exists multa_acordos_escola on public.multa_acordos (escola_id, estado);

alter table public.multa_acordos enable row level security;
revoke all on public.multa_acordos from anon;
revoke insert, update, delete on public.multa_acordos from authenticated;
grant select on public.multa_acordos to authenticated;
drop policy if exists multa_acordos_ler on public.multa_acordos;
create policy multa_acordos_ler on public.multa_acordos for select to authenticated
  using (escola_id = public.minha_escola() and coalesce(public.meu_perfil_txt(),'') in
         ('gestor','director','gestor-financeiro','secretario','dir-pedagogico','dir-ciclo'));

create or replace function public.multa_acordo_gravar(p_aluno uuid, p_original numeric, p_aprovado numeric, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_esc uuid := public.minha_escola(); v_per text := public.meu_perfil_txt(); v_nome text; v_id uuid;
begin
  if v_esc is null or coalesce(v_per,'') not in ('gestor','director','gestor-financeiro') then
    raise exception 'Só a direcção pode acordar ou perdoar multas.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.alunos where id = p_aluno and escola_id = v_esc) then raise exception 'Aluno desconhecido.'; end if;
  if p_original is null or p_original < 0 or p_aprovado is null or p_aprovado < 0 or p_aprovado > p_original then
    raise exception 'O valor acordado tem de estar entre 0 e a multa actual.';
  end if;
  select coalesce(nullif(nome,''), nome_completo, email) into v_nome from public.perfis where id = auth.uid();
  update public.multa_acordos set estado='anulado', anulado_por=v_nome, anulado_em=now()
   where escola_id=v_esc and aluno_id=p_aluno and estado='pendente';
  insert into public.multa_acordos (escola_id, aluno_id, valor_original, valor_aprovado, motivo, estado, por)
  values (v_esc, p_aluno, round(p_original), round(p_aprovado), nullif(left(trim(coalesce(p_motivo,'')),300),''), 'pendente', v_nome)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'por', v_nome);
end $$;

create or replace function public.multa_acordo_remover(p_aluno uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_esc uuid := public.minha_escola(); v_per text := public.meu_perfil_txt(); v_nome text; n int;
begin
  if v_esc is null or coalesce(v_per,'') not in ('gestor','director','gestor-financeiro') then
    raise exception 'Só a direcção pode anular acordos de multa.' using errcode = '42501';
  end if;
  select coalesce(nullif(nome,''), nome_completo, email) into v_nome from public.perfis where id = auth.uid();
  update public.multa_acordos set estado='anulado', anulado_por=v_nome, anulado_em=now()
   where escola_id=v_esc and aluno_id=p_aluno and estado='pendente';
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'anulados', n);
end $$;

create or replace function public.multa_acordo_liquidar(p_aluno uuid, p_pagamento text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_esc uuid := public.minha_escola(); v_per text := public.meu_perfil_txt(); v_nome text; n int;
begin
  if v_esc is null or coalesce(v_per,'') not in ('gestor','director','gestor-financeiro','secretario') then
    raise exception 'Sem permissão.' using errcode = '42501';
  end if;
  select coalesce(nullif(nome,''), nome_completo, email) into v_nome from public.perfis where id = auth.uid();
  update public.multa_acordos set estado='liquidado', pagamento_id=left(p_pagamento,80), liquidado_por=v_nome, liquidado_em=now()
   where escola_id=v_esc and aluno_id=p_aluno and estado='pendente';
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'liquidados', n);
end $$;

revoke all on function public.multa_acordo_gravar(uuid,numeric,numeric,text) from public, anon;
revoke all on function public.multa_acordo_remover(uuid) from public, anon;
revoke all on function public.multa_acordo_liquidar(uuid,text) from public, anon;
grant execute on function public.multa_acordo_gravar(uuid,numeric,numeric,text) to authenticated;
grant execute on function public.multa_acordo_remover(uuid) to authenticated;
grant execute on function public.multa_acordo_liquidar(uuid,text) to authenticated;

-- trazer os acordos que estavam na configuração (só chaves que são alunos desta escola)
insert into public.multa_acordos (escola_id, aluno_id, valor_original, valor_aprovado, motivo, estado, por, em, pagamento_id, liquidado_por, liquidado_em)
select e.id, a.id,
       coalesce((x.value->>'valorOriginal')::numeric,0), coalesce((x.value->>'valorAprovado')::numeric,0),
       x.value->>'motivo',
       case when x.value->>'estado' in ('pendente','liquidado') then x.value->>'estado' else 'anulado' end,
       x.value->>'por', coalesce((x.value->>'em')::timestamptz, now()),
       x.value->>'pagamentoId', x.value->>'liquidadoPor', (x.value->>'liquidadoEm')::timestamptz
from public.escolas e
cross join lateral jsonb_each(coalesce(e.config->'multaAcordos','{}'::jsonb)) x
join public.alunos a on a.id::text = x.key and a.escola_id = e.id
where not exists (select 1 from public.multa_acordos m where m.escola_id=e.id and m.aluno_id=a.id);
