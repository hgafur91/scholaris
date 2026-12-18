-- ═══ Saída de alunos (desistência / transferência / anulação) e regresso ═══
-- O aluno e o seu histórico ficam; só a matrícula do ano muda de estado.
-- · Anular: direcção (gestor, director) e secretaria.
-- · Reactivar: só a direcção (gestor, director).
-- Na app, as propinas por pagar a partir do mês de saída deixam de contar
-- no esperado e na dívida; as que ficaram por pagar antes da saída passam
-- a «dívida de alunos que saíram», fora da dívida corrente.

alter table public.matriculas
  add column if not exists saida_por     text,
  add column if not exists saida_em      timestamptz,
  add column if not exists data_regresso date,
  add column if not exists regresso_por  text,
  add column if not exists regresso_em   timestamptz;

-- perfil de quem está ligado (lido da tabela, não do token)
create or replace function public.meu_perfil_txt()
returns text language sql stable security definer set search_path = public as $$
  select perfil::text from public.perfis where id = auth.uid()
$$;
revoke all on function public.meu_perfil_txt() from public, anon;
grant execute on function public.meu_perfil_txt() to authenticated;

-- Só a direcção pode tirar uma matrícula do estado de saída, mesmo por update directo.
create or replace function public.matricula_proteger_regresso()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;   -- SQL Editor / serviço
  if old.estado::text in ('desistente','transferida','anulada')
     and new.estado::text not in ('desistente','transferida','anulada')
     and coalesce(public.meu_perfil_txt(),'') not in ('gestor','director') then
    raise exception 'Só a direcção pode reactivar uma matrícula anulada.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_matricula_proteger_regresso on public.matriculas;
create trigger trg_matricula_proteger_regresso before update on public.matriculas
  for each row execute function public.matricula_proteger_regresso();

-- Anular a matrícula do ano (aluno sai)
create or replace function public.matricula_anular(p_aluno uuid, p_ano uuid, p_estado text, p_motivo text, p_data date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_esc uuid := public.minha_escola();
  v_per text := public.meu_perfil_txt();
  v_nome text;
  v_ano  int;
  v_m    public.matriculas%rowtype;
begin
  if v_esc is null or coalesce(v_per,'') not in ('gestor','director','secretario') then
    raise exception 'Sem permissão para anular matrículas.' using errcode = '42501';
  end if;
  if p_estado not in ('desistente','transferida','anulada') then
    raise exception 'Motivo de saída inválido.';
  end if;
  if p_data is null or p_data > (now() at time zone 'Africa/Maputo')::date then
    raise exception 'A data de saída não pode ser futura.';
  end if;
  select ano into v_ano from public.anos_lectivos where id = p_ano and escola_id = v_esc;
  if v_ano is null then raise exception 'Ano lectivo desconhecido.'; end if;
  if extract(year from p_data)::int <> v_ano then
    raise exception 'A data de saída tem de ser do ano lectivo %.', v_ano;
  end if;
  select * into v_m from public.matriculas
   where aluno_id = p_aluno and ano_lectivo_id = p_ano and escola_id = v_esc
     and estado::text = 'activa'
   order by created_at desc limit 1;
  if v_m.id is null then raise exception 'O aluno não tem matrícula activa neste ano.'; end if;
  if v_m.data_regresso is not null and p_data < v_m.data_regresso then
    raise exception 'A data de saída não pode ser anterior ao regresso (%).', to_char(v_m.data_regresso,'DD/MM/YYYY');
  end if;
  select coalesce(nullif(nome,''), nome_completo, email) into v_nome from public.perfis where id = auth.uid();
  update public.matriculas
     set estado = p_estado::estado_matricula, data_saida = p_data,
         motivo_saida = nullif(left(trim(coalesce(p_motivo,'')),300),''),
         saida_por = v_nome, saida_em = now(),
         data_regresso = null, regresso_por = null, regresso_em = null
   where id = v_m.id;
  return jsonb_build_object('ok', true, 'matricula', v_m.id, 'estado', p_estado, 'data_saida', p_data, 'por', v_nome);
end $$;

-- Reactivar (aluno regressa): volta a contar a partir do mês de regresso
create or replace function public.matricula_reactivar(p_aluno uuid, p_ano uuid, p_data date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_esc uuid := public.minha_escola();
  v_per text := public.meu_perfil_txt();
  v_nome text;
  v_m    public.matriculas%rowtype;
begin
  if v_esc is null or coalesce(v_per,'') not in ('gestor','director') then
    raise exception 'Só a direcção pode reactivar matrículas.' using errcode = '42501';
  end if;
  select * into v_m from public.matriculas
   where aluno_id = p_aluno and ano_lectivo_id = p_ano and escola_id = v_esc
     and estado::text in ('desistente','transferida','anulada')
   order by created_at desc limit 1;
  if v_m.id is null then raise exception 'O aluno não tem matrícula anulada neste ano.'; end if;
  if p_data is null or p_data > (now() at time zone 'Africa/Maputo')::date then
    raise exception 'A data de regresso não pode ser futura.';
  end if;
  if v_m.data_saida is not null and p_data < v_m.data_saida then
    raise exception 'O regresso não pode ser antes da saída (%).', to_char(v_m.data_saida,'DD/MM/YYYY');
  end if;
  select coalesce(nullif(nome,''), nome_completo, email) into v_nome from public.perfis where id = auth.uid();
  update public.matriculas
     set estado = 'activa', data_regresso = p_data, regresso_por = v_nome, regresso_em = now()
   where id = v_m.id;
  update public.alunos set ativo = true where id = p_aluno and escola_id = v_esc;
  return jsonb_build_object('ok', true, 'matricula', v_m.id, 'data_regresso', p_data, 'por', v_nome);
end $$;

revoke all on function public.matricula_anular(uuid,uuid,text,text,date) from public, anon;
revoke all on function public.matricula_reactivar(uuid,uuid,date) from public, anon;
grant execute on function public.matricula_anular(uuid,uuid,text,text,date) to authenticated;
grant execute on function public.matricula_reactivar(uuid,uuid,date) to authenticated;
