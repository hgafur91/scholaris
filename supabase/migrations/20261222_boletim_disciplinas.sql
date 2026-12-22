-- Boletim: disciplinas avaliadas na turma de cada aluno (só os nomes, nunca notas de colegas).
-- A família só lê as notas do seu educando; sem isto, uma disciplina em falta para ele
-- desapareceria do boletim em vez de aparecer como «nota em falta».
create or replace function public.boletim_disciplinas(p_alunos uuid[], p_ano int)
returns table(aluno_id uuid, disciplina text)
language sql stable security definer
set search_path = public, pg_temp
as $$
  with permitidos as (
    select a.id
      from public.alunos a
     where a.id = any(p_alunos)
       and not public.sou_portaria()
       and (   (public.sou_staff() and a.escola_id = public.minha_escola())
            or a.id = (select p.aluno_id from public.perfis p where p.id = auth.uid())
            or a.id in (select public.meus_educandos()) )
  )
  select distinct m.aluno_id, n.disciplina::text
    from permitidos x
    join public.matriculas m    on m.aluno_id = x.id
    join public.anos_lectivos y on y.id = m.ano_lectivo_id and y.ano::text = p_ano::text
    join public.notas n         on n.turma_id = m.turma_id
   where n.disciplina is not null
     and (n.as1 is not null or n.as2 is not null or n.ap is not null);
$$;
revoke all on function public.boletim_disciplinas(uuid[], int) from public, anon;
grant execute on function public.boletim_disciplinas(uuid[], int) to authenticated;
