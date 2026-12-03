-- Uma só factura activa (emitida ou liquidada) por aluno, ano lectivo e mês.
-- Anuladas e substituídas não contam: ficam na série com o seu número.
-- Impede a factura repetida que saía com duplo clique ou pedidos ao mesmo tempo.

-- 1) Antes de criar a regra, ver se há repetidas (tem de dar zero linhas):
select escola_id, aluno_num, ano, mes, count(*) as n, string_agg(numero, ', ' order by emitida_em) as facturas
from public.facturas
where estado in ('emitida','liquidada')
group by escola_id, aluno_num, ano, mes
having count(*) > 1;

-- 2) A regra:
create unique index if not exists facturas_um_mes_activa
  on public.facturas (escola_id, aluno_num, ano, mes)
  where estado in ('emitida','liquidada');
