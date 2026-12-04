-- Scholaris iQRA — dossier de documentos do aluno (portado do Atlântico, v6.232 + RLS 20260920)
-- Idempotente. Os ficheiros ficam no bucket privado «escola-ficheiros» (já existe, com as mesmas
-- regras do Atlântico: <escola>/documentos/<nº aluno>/… só a administração, o encarregado e o próprio).

begin;

create table if not exists public.documentos_aluno (
  id             uuid primary key default gen_random_uuid(),
  escola_id      uuid not null references public.escolas(id) on delete cascade,
  aluno_id       uuid not null references public.alunos(id) on delete cascade,
  tipo           text not null,
  nome_ficheiro  text,
  path           text not null,
  mime           text,
  tamanho        integer,
  ano            integer,
  obs            text,
  carregado_por  text,
  criado_em      timestamptz not null default now()
);

create index if not exists idx_docal_escola on public.documentos_aluno(escola_id);
create index if not exists idx_docal_aluno  on public.documentos_aluno(aluno_id);
create index if not exists idx_docal_tipo   on public.documentos_aluno(escola_id, tipo);

alter table public.documentos_aluno enable row level security;

-- Administração (gestor, direcção, secretaria): tudo, só na sua escola. O professor não vê.
drop policy if exists docal_admin on public.documentos_aluno;
create policy docal_admin on public.documentos_aluno for all to authenticated
  using      ( escola_id = public.minha_escola() and public.sou_admin() )
  with check ( escola_id = public.minha_escola() and public.sou_admin() );

-- Encarregado: só vê os documentos dos seus educandos.
drop policy if exists docal_enc_ve on public.documentos_aluno;
create policy docal_enc_ve on public.documentos_aluno for select
  using ( aluno_id in (select public.meus_educandos()) );

-- Portaria: nada (como nas outras tabelas).
drop policy if exists portaria_nada on public.documentos_aluno;
create policy portaria_nada on public.documentos_aluno as restrictive for all
  using      ( not (select public.sou_portaria()) )
  with check ( not (select public.sou_portaria()) );

-- Mesma lista de documentos exigidos do Atlântico; editável nas Configurações.
update public.escolas set config = jsonb_set(coalesce(config,'{}'::jsonb), '{documentosExigidos}', '[
  {"chave":"id_aluno",       "label":"Cédula pessoal, certidão de nascimento ou BI do aluno", "obrigatorio":true},
  {"chave":"bi_encarregado", "label":"BI do encarregado",                                     "obrigatorio":true},
  {"chave":"habilitacoes",   "label":"Certificado ou declaração de habilitações da classe anterior", "obrigatorio":true},
  {"chave":"fotos",          "label":"2 fotografias tipo passe",                              "obrigatorio":true},
  {"chave":"transferencia",  "label":"Ficha de transferência (se vem de outra escola)",       "obrigatorio":false},
  {"chave":"vacinas",        "label":"Boletim de vacinas",                                    "obrigatorio":false},
  {"chave":"nuit",           "label":"NUIT",                                                  "obrigatorio":false},
  {"chave":"morada",         "label":"Comprovativo de morada",                                "obrigatorio":false}
]'::jsonb, true)
 where not (coalesce(config,'{}'::jsonb) ? 'documentosExigidos');

commit;

notify pgrst, 'reload schema';
