-- 2026-12-02 — Ficha de inscrição (assistente), forma de pagamento e desconto de irmão
--
-- 1. alunos.ficha      : tudo o que a ficha em papel traz e não tem coluna própria
--                        (apelido, emissão do BI, nacionalidade, morada, pai, mãe,
--                        profissão/trabalho do encarregado, condição de saúde…).
-- 2. matriculas.grupo  : grupo A, B ou C (só 10ª, 11ª e 12ª), por ano.
-- 3. matriculas.modalidade_pagamento : anual (5 %), semestral (4 %), trimestral (2 %)
--                        ou mensal (sem desconto), escolhida no Termo de Responsabilidade.
-- 4. recalcular_desconto_irmaos : educandos do mesmo encarregado matriculados no mesmo
--                        ano → o mais velho paga a propina inteira, os mais novos têm 5 %.
--                        Grava-se como bolsa (motivo «Desconto de irmão») para que todos os
--                        cálculos de propina já existentes o apliquem; nunca mexe numa
--                        bolsa verdadeira (outro motivo).

alter table public.alunos add column if not exists ficha jsonb not null default '{}'::jsonb;

alter table public.matriculas add column if not exists grupo text;
alter table public.matriculas drop constraint if exists matriculas_grupo_check;
alter table public.matriculas add constraint matriculas_grupo_check
  check (grupo is null or (grupo in ('A','B','C') and classe >= 10));

alter table public.matriculas add column if not exists modalidade_pagamento text not null default 'mensal';
alter table public.matriculas drop constraint if exists matriculas_modalidade_check;
alter table public.matriculas add constraint matriculas_modalidade_check
  check (modalidade_pagamento in ('anual','semestral','trimestral','mensal'));

create or replace function public.recalcular_desconto_irmaos(p_aluno uuid, p_ano_lectivo uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_esc uuid; v_enc uuid; v_bi text;
  r record; i int := 0;
begin
  select escola_id, encarregado_id, nullif(upper(regexp_replace(coalesce(encarregado_bi,''),'\s','','g')),'')
    into v_esc, v_enc, v_bi
    from alunos where id = p_aluno;
  if v_esc is null then raise exception 'Aluno não encontrado'; end if;
  if v_esc <> minha_escola() or not sou_admin() then raise exception 'Sem permissão'; end if;
  if v_enc is null and v_bi is null then return; end if;
  -- completar a chave pela ficha do encarregado (B.I. ↔ id)
  if v_bi is null then
    select nullif(upper(regexp_replace(coalesce(bi,''),'\s','','g')),'') into v_bi from encarregados where id = v_enc;
  end if;
  if v_enc is null then
    select id into v_enc from encarregados
     where escola_id = v_esc and upper(regexp_replace(coalesce(bi,''),'\s','','g')) = v_bi limit 1;
  end if;

  for r in
    select a.id, a.bolsa_pct, a.bolsa_motivo
      from alunos a
     where a.escola_id = v_esc and a.ativo
       and ( (v_enc is not null and a.encarregado_id = v_enc)
          or (v_bi  is not null and upper(regexp_replace(coalesce(a.encarregado_bi,''),'\s','','g')) = v_bi) )
       and exists (select 1 from matriculas m
                    where m.aluno_id = a.id and m.ano_lectivo_id = p_ano_lectivo
                      and m.estado::text in ('activa','pendente'))
     order by a.data_nascimento nulls first, a.created_at
  loop
    i := i + 1;
    if coalesce(r.bolsa_pct,0) = 0 or r.bolsa_motivo = 'Desconto de irmão' then
      if i = 1 then
        update alunos set bolsa_pct = 0, bolsa_motivo = null
         where id = r.id and r.bolsa_motivo = 'Desconto de irmão';
      else
        update alunos set bolsa_pct = 5, bolsa_motivo = 'Desconto de irmão'
         where id = r.id and (bolsa_pct is distinct from 5 or bolsa_motivo is distinct from 'Desconto de irmão');
      end if;
    end if;
  end loop;
end $$;

revoke all on function public.recalcular_desconto_irmaos(uuid, uuid) from public, anon;
grant execute on function public.recalcular_desconto_irmaos(uuid, uuid) to authenticated;

