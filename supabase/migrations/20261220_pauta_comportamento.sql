-- ═══ Comportamento da pauta (MB / B / S / NS) por aluno, ano e trimestre ═══
-- Antes ficava só na memória do browser e perdia-se ao recarregar.
-- Ler e gravar: pessoal da escola (não famílias nem portaria).

create table if not exists public.pauta_comportamento (
  escola_id     uuid not null references public.escolas(id) on delete cascade,
  aluno_id      uuid not null references public.alunos(id) on delete cascade,
  ano           int  not null check (ano between 2000 and 2100),
  trimestre     smallint not null check (trimestre between 1 and 3),
  valor         text not null default '' check (valor in ('','MB','B','S','NS')),
  actualizado_por text,
  actualizado_em  timestamptz not null default now(),
  primary key (aluno_id, ano, trimestre)
);
create index if not exists pauta_comportamento_escola on public.pauta_comportamento (escola_id, ano);

alter table public.pauta_comportamento enable row level security;
revoke all on public.pauta_comportamento from anon;
grant select, insert, update on public.pauta_comportamento to authenticated;

drop policy if exists pauta_comp_ler on public.pauta_comportamento;
create policy pauta_comp_ler on public.pauta_comportamento for select to authenticated
  using (escola_id = public.minha_escola() and not public.sou_familia() and not public.sou_portaria());

drop policy if exists pauta_comp_inserir on public.pauta_comportamento;
create policy pauta_comp_inserir on public.pauta_comportamento for insert to authenticated
  with check (escola_id = public.minha_escola() and not public.sou_familia() and not public.sou_portaria()
              and exists (select 1 from public.alunos a where a.id = aluno_id and a.escola_id = public.minha_escola()));

drop policy if exists pauta_comp_alterar on public.pauta_comportamento;
create policy pauta_comp_alterar on public.pauta_comportamento for update to authenticated
  using (escola_id = public.minha_escola() and not public.sou_familia() and not public.sou_portaria())
  with check (escola_id = public.minha_escola() and not public.sou_familia() and not public.sou_portaria()
              and exists (select 1 from public.alunos a where a.id = aluno_id and a.escola_id = public.minha_escola()));
