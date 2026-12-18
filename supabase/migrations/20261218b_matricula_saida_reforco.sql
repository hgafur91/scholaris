-- ═══ Saída de alunos — reforço (revisão de segurança) ═══
-- · Os campos de saída/regresso e a entrada/saída dos estados desistente,
--   transferida e anulada só mudam pelos RPCs ou pela direcção (gestor, director).
--   Antes, uma secretaria podia fazer UPDATE directo e apagar dívida sem rasto.
-- · A secretaria só pode datar uma saída até 30 dias para trás; datas mais
--   antigas (que tiram mais meses vencidos da dívida) ficam para a direcção.
-- · Bloqueio da linha (FOR UPDATE) contra anular/reactivar em simultâneo.

create or replace function public.matricula_proteger_regresso()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  saida constant text[] := array['desistente','transferida','anulada'];
begin
  if auth.uid() is null then return new; end if;                          -- SQL Editor / serviço
  if current_setting('app.matricula_rpc', true) = '1' then return new; end if;
  if coalesce(public.meu_perfil_txt(),'') in ('gestor','director') then return new; end if;
  if (old.estado::text = any(saida)) is distinct from (new.estado::text = any(saida))
     or (old.estado::text = any(saida) and new.estado is distinct from old.estado) then
    raise exception 'A saída e o regresso de um aluno fazem-se pelos botões «Anular matrícula» e «Reactivar».' using errcode = '42501';
  end if;
  if new.data_regresso is distinct from old.data_regresso
     or new.saida_por    is distinct from old.saida_por
     or new.saida_em     is distinct from old.saida_em
     or new.regresso_por is distinct from old.regresso_por
     or new.regresso_em  is distinct from old.regresso_em
     or ((old.estado::text = any(saida) or old.data_regresso is not null)
         and new.data_saida is distinct from old.data_saida) then
    raise exception 'Os dados de saída e regresso só mudam pelos botões «Anular matrícula» e «Reactivar».' using errcode = '42501';
  end if;
  return new;
end $$;

create or replace function public.matricula_anular(p_aluno uuid, p_ano uuid, p_estado text, p_motivo text, p_data date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_esc uuid := public.minha_escola();
  v_per text := public.meu_perfil_txt();
  v_hoje date := (now() at time zone 'Africa/Maputo')::date;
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
  if p_data is null or p_data > v_hoje then
    raise exception 'A data de saída não pode ser futura.';
  end if;
  if v_per = 'secretario' and p_data < v_hoje - 30 then
    raise exception 'A secretaria só pode registar saídas dos últimos 30 dias. Para uma data anterior, peça à direcção.' using errcode = '42501';
  end if;
  select ano into v_ano from public.anos_lectivos where id = p_ano and escola_id = v_esc;
  if v_ano is null then raise exception 'Ano lectivo desconhecido.'; end if;
  if extract(year from p_data)::int <> v_ano then
    raise exception 'A data de saída tem de ser do ano lectivo %.', v_ano;
  end if;
  select * into v_m from public.matriculas
   where aluno_id = p_aluno and ano_lectivo_id = p_ano and escola_id = v_esc
     and estado::text = 'activa'
   for update;
  if v_m.id is null then raise exception 'O aluno não tem matrícula activa neste ano.'; end if;
  if v_m.data_regresso is not null and p_data < v_m.data_regresso then
    raise exception 'A data de saída não pode ser anterior ao regresso (%).', to_char(v_m.data_regresso,'DD/MM/YYYY');
  end if;
  select coalesce(nullif(nome,''), nome_completo, email) into v_nome from public.perfis where id = auth.uid();
  perform set_config('app.matricula_rpc','1',true);
  update public.matriculas
     set estado = p_estado::estado_matricula, data_saida = p_data,
         motivo_saida = nullif(left(trim(coalesce(p_motivo,'')),300),''),
         saida_por = v_nome, saida_em = now(),
         data_regresso = null, regresso_por = null, regresso_em = null
   where id = v_m.id;
  perform set_config('app.matricula_rpc','',true);
  return jsonb_build_object('ok', true, 'matricula', v_m.id, 'estado', p_estado, 'data_saida', p_data, 'por', v_nome);
end $$;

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
   for update;
  if v_m.id is null then raise exception 'O aluno não tem matrícula anulada neste ano.'; end if;
  if p_data is null or p_data > (now() at time zone 'Africa/Maputo')::date then
    raise exception 'A data de regresso não pode ser futura.';
  end if;
  if v_m.data_saida is not null and p_data < v_m.data_saida then
    raise exception 'O regresso não pode ser antes da saída (%).', to_char(v_m.data_saida,'DD/MM/YYYY');
  end if;
  select coalesce(nullif(nome,''), nome_completo, email) into v_nome from public.perfis where id = auth.uid();
  perform set_config('app.matricula_rpc','1',true);
  update public.matriculas
     set estado = 'activa', data_regresso = p_data, regresso_por = v_nome, regresso_em = now()
   where id = v_m.id;
  perform set_config('app.matricula_rpc','',true);
  return jsonb_build_object('ok', true, 'matricula', v_m.id, 'data_regresso', p_data, 'por', v_nome);
end $$;
