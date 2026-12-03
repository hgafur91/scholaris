-- v6.306 / v6.285 — Auditoria no servidor também nas DESPESAS (inclui Caixa Semanal e salários).
-- 1) a função de auditoria passa a identificar a despesa (desp_id, descrição) e o valor (coluna «valor»);
--    para as outras tabelas fica tudo igual.
-- 2) gatilho trg_auditoria_servidor em public.despesas.
create or replace function public.auditoria_servidor()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $f$
declare
  novo   jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
  velho  jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  linha  jsonb := coalesce(novo, velho);
  quem   text;
  papel  text;
  det    text := '';
  k      text;
  escola uuid;
  v_ant  numeric;
  v_dep  numeric;
begin
  -- campos alterados (ignora carimbos de data)
  if tg_op = 'UPDATE' then
    for k in select jsonb_object_keys(novo) loop
      continue when k in ('updated_at','created_at','criado_em','actualizado_em');
      if (novo -> k) is distinct from (velho -> k) then
        det := det || k || ': ' || left(coalesce(velho ->> k, '∅'), 60)
                   || ' → ' || left(coalesce(novo ->> k, '∅'), 60) || '; ';
      end if;
    end loop;
    if det = '' then return null; end if;   -- nada mudou de facto
  elsif tg_op = 'INSERT' then
    det := 'criado';
  else
    det := 'apagado';
  end if;
  -- despesas: dizer o quê (descrição, categoria, data) ao criar/apagar
  if tg_op <> 'UPDATE' and linha ? 'descricao' then
    det := det || ': ' || left(coalesce(linha ->> 'descricao', ''), 120)
               || ' · ' || coalesce(linha ->> 'categoria', '') || ' · ' || coalesce(linha ->> 'data_desp', '');
  end if;

  if auth.uid() is null then
    quem := 'sistema (chave de administração)';
  else
    select coalesce(p.nome_completo, p.id::text), p.perfil::text
      into quem, papel
      from public.perfis p where p.id = auth.uid();
    quem := coalesce(quem, auth.uid()::text);
  end if;

  if (linha ->> 'escola_id') ~* '^[0-9a-f-]{36}$' then
    escola := (linha ->> 'escola_id')::uuid;
  end if;
  if (velho ->> 'valor_total') ~ '^-?[0-9]+(\.[0-9]+)?$' then v_ant := (velho ->> 'valor_total')::numeric;
  elsif (velho ->> 'valor') ~ '^-?[0-9]+(\.[0-9]+)?$' then v_ant := (velho ->> 'valor')::numeric; end if;
  if (novo  ->> 'valor_total') ~ '^-?[0-9]+(\.[0-9]+)?$' then v_dep := (novo  ->> 'valor_total')::numeric;
  elsif (novo  ->> 'valor') ~ '^-?[0-9]+(\.[0-9]+)?$' then v_dep := (novo  ->> 'valor')::numeric; end if;

  insert into public.auditoria
    (escola_id, session_id, utilizador, role, accao, entidade, detalhe, valor_antes, valor_depois)
  values
    (escola, 'servidor', quem, coalesce(papel, 'sistema'),
     'SERVIDOR_' || upper(tg_table_name) || '_' || tg_op,
     tg_table_name || ' ' || coalesce(linha ->> 'numero', linha ->> 'aluno_num',
                                      linha ->> 'nome_completo', linha ->> 'desp_id', linha ->> 'id', ''),
     left(det, 900), v_ant, v_dep);
  return null;
exception when others then
  -- a auditoria nunca deve impedir a operação; fica o aviso no registo do Postgres
  raise warning 'auditoria_servidor (%): %', tg_table_name, sqlerrm;
  return null;
end
$f$;

drop trigger if exists trg_auditoria_servidor on public.despesas;
create trigger trg_auditoria_servidor after insert or update or delete on public.despesas
  for each row execute function public.auditoria_servidor();

-- Verificação: select tgname from pg_trigger where tgrelid = 'public.despesas'::regclass and not tgisinternal;
