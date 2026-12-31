---
name: spec-check
description: Utilitário do framework. O portão de testes - um script (check.sh) que decide o que rodar a partir do git diff e do mapa em .claude/spec-check.json, roda fora da sessão do modelo, guarda pelo hash do código o que já passou, repete depois de uma falha só o que falhou e o que mudou, e grava o resultado. Tem três modos - passo (testes do passo, build e lint), mudanca (suíte padrão, build e lint inteiros, integração e tela só do que mudou) e versao (tudo inteiro) - e o auditar, que confere o spec-check.json com o repo (comando inexistente, linha morta do mapa, teste que nenhuma linha alcança). Chamado pelo spec-executor, pelo spec-lead e pela spec-release, e usado para gerar o spec-check.json de um projeto. Usar para rodar o portão na mão ou para criar ou corrigir o mapa de impacto.
argument-hint: "[passo <comandos> | mudanca | versao | esperar]"
---

# Objetivo

Tirar dos agents a execução dos testes. Quem escreve código não escolhe o que rodar, não vigia
log e não repete o que já passou: chama o script e lê o resultado.

# Como chamar

Sempre da raiz do projeto:

```
sh .claude/skills/spec-check/check.sh passo '<comando de teste>' ['<comando>' …]
sh .claude/skills/spec-check/check.sh mudanca
sh .claude/skills/spec-check/check.sh versao
sh .claude/skills/spec-check/check.sh esperar
sh .claude/skills/spec-check/check.sh auditar
```

| Modo | Quem chama | Roda |
|---|---|---|
| `passo` | executor, lead | os comandos dados, build e lint |
| `mudanca` | lead, antes da revisão final | o mapa dos testes do diff; lint, build e suíte padrão inteiros; verdes, integração e tela **por impacto** |
| `versao` | `/spec-release` | lint, build e suíte, sem cache; integração e tela **inteiras**, menos a que já passou inteira neste mesmo código há menos de 24 h |
| `auditar` | quem gera ou edita o `spec-check.json` | confere o arquivo com o repo (abaixo); não roda teste |

**Rodada seguinte.** Cada `mudanca` guarda, para integração e tela, a árvore em que rodou, o que
rodou e o que falhou (`.git/spec-check/estado-<tipo>/`). A seguinte roda só **o que falhou e o
que o código mudou desde então**: o resto já passou naquele código. Uma falha entre 2808 testes
repete 1 spec, não 2808; a correção dos bloqueantes repete só o que ela alcança. O arquivo de
`*_inteira` que continua no diff não pede outra rodada inteira, só o que mudou de novo desde a
última. Sem `*_falhas`, não se sabe o que falhou: a rodada inteira que falhou se repete inteira.

O `*_falhas` lê o log da rodada anterior **só quando a seguinte começa**. Falhou e ele não existe →
escreva-o antes de rodar de novo, e a rodada já repete só o que falhou. O mesmo vale para o
`pulos_manuais`. Falha de ambiente (o emulador que não abriu a tempo) não é diferente: resolva o
ambiente e rode de novo, e só aquele teste se repete.

| Saída | Significa | O que fazer |
|---|---|---|
| `0` | verde | siga |
| `1` | vermelho (no `auditar`: o arquivo tem problema) | leia o fim da saída, impresso pelo script, e corrija |
| `2` | passou, mas pulou teste fora do `pulos_manuais` | monte a precondição (`behavior.md`, regra 3) e rode de novo |
| `3` | ainda rodando | `check.sh esperar`, quantas vezes precisar |
| `4` | uso errado ou config inválida | corrija o comando ou o `spec-check.json` |

O script espera até 9 min por chamada, dentro do limite da ferramenta. Chame-o com timeout de
600000 ms, sem embrulhar em `timeout`, e sem laço de `grep` ou `sleep` (`behavior.md`, regra 8).
Na sessão principal, rodada longa (tela inteira, `versao`) se espera em segundo plano:
`SPEC_CHECK_ESPERA=0 sh .claude/skills/spec-check/check.sh esperar` com `run_in_background`, que
só volta no fim, e a ferramenta chama você quando ele sair. Um turno, em vez de um a cada 9 min.

**Cache.** Comando que passou sem pulo não roda de novo sobre o mesmo código. O hash vem da
árvore de trabalho, com o que não está em stage, e ignora `docs/` e `*.md`: marcar um checkbox
não invalida a prova. Falha e pulo nunca entram no cache. O modo `versao` só aproveita a integração
e a tela que passaram **inteiras** no mesmo código há menos de 24 h: o que passou por impacto não
serve, e o limite existe porque o ambiente muda sem mudar o código.

**Resultado.** `.git/spec-check/ultimo.json` traz `status` (`verde`, `vermelho` ou `pulou`) e, por
etapa, `resultado`, `duracao_s`, `alcance`, `comando`, `log` e `pulos`. Resultados de etapa:
`ok`, `cache`, `falhou`, `pulou`, `nenhum_alvo`, `nao_rodou` e `n/a`. No `mudanca`, a primeira etapa
é `mapa` (abaixo). O `pulos_manuais` do topo repete a lista da config em toda rodada: é o que
continua sem prova, mesmo com o status `verde`.

# O `.claude/spec-check.json`

É do projeto: a `/spec-upgrade` não o sobrescreve, só corrige o que o `auditar` aponta. Tudo nele é
fato tirado do repo (`docs.md`), então o agente o gera e corrige sem perguntar. Só texto e lista de
textos; chave desconhecida é erro.

```json
{
  "suite": "go tool task test",
  "build": "go tool task build",
  "lint": "go tool task lint",
  "tela": "go tool task test:e2e",
  "tela_impacto": "go tool task test:e2e -- {alvos}",
  "tela_mapa": [
    "frontend/src/features/{x}/ => e2e/{x}*.spec.ts",
    "e2e/{x}.spec.ts => e2e/{x}.spec.ts"
  ],
  "tela_testes": ["e2e/*.spec.ts"],
  "tela_inteira": ["frontend/src/components/ui/", "frontend/src/styles/", "playwright.config.ts", "e2e/support/", "taskfiles/e2e.yml", "package-lock.json"],
  "tela_falhas": "awk '/^ +[0-9]+ (did not run|interrupted)/ { corte = 1 } /^ +[0-9]+\\) \\[/ { sub(/:[0-9].*/, \"\"); sub(/.* › /, \"\"); f[\"e2e/\" $0] = 1 } END { if (!corte) for (k in f) print k }'"
}
```

| Chave | O que é |
|---|---|
| `suite`, `build`, `lint` | o comando de cada um; o que o projeto não tem fica de fora |
| `integracao`, `tela` | o comando **inteiro** |
| `integracao_impacto`, `tela_impacto` | o comando com `{alvos}`. Precisa do mesmo ambiente do inteiro: se a task exporta variáveis ou sobe serviços, passe por ela |
| `*_mapa` | `padrão => alvo`. No padrão: `{x}` captura um segmento (um por linha), `*` não cruza `/`, `**` cruza, e `/` no fim é a pasta inteira. No alvo: `{x}` é o capturado e `*` é glob; alvo que não existe é ignorado |
| `*_testes` | onde ficam os arquivos de teste daquele tipo. É o que permite achar o teste que nenhuma linha do mapa alcança |
| `*_alvos` | comando que lê os arquivos alterados na entrada e escreve um alvo por linha, para o que o mapa não expressa |
| `*_inteira` | padrões que pedem o comando inteiro: o que, mudando, pode quebrar **qualquer** tela ou teste — componente compartilhado, estilos, config do runner, apoio dos testes, lockfile, o arquivo das tasks de teste. Arquivo misto não entra (abaixo) |
| `*_falhas` | comando que lê o log da rodada na entrada e escreve os alvos que **falharam ou pularam**, um por linha, como o `*_impacto` os aceita. Rodada cortada no meio → escreve também o que não rodou ou, se não dá para saber, nada. É o que deixa a rodada seguinte repetir só isso; toda config com `*_impacto` tem o seu |
| `pulos_manuais` | nomes dos testes que **só uma pessoa** consegue exercer (abaixo) |

Arquivo que não casa com nada não tem alvo: backend sem spec de tela não dispara o teste de tela.
Sem `*_impacto`, o comando inteiro roda na `mudanca`, uma vez.

**O próprio `spec-check.json` no diff** se compara, chave por chave, com o do `HEAD` (na rodada
seguinte, com o da rodada anterior), e cada tipo olha só as chaves dele:

| Mudou | Integração ou tela daquele tipo |
|---|---|
| `*_mapa`, `*_alvos`, `*_inteira` | por impacto, com o mapa **antigo e o novo juntos**: a linha apagada ou estreitada não esconde o teste que alcançava, e a linha nova já leva ao dela |
| o comando do tipo (`integracao`/`tela` ou `*_impacto`) | inteira, como a config do runner |
| as chaves do outro tipo, `suite`, `build`, `lint`, `*_testes`, `*_falhas` | nada a mais |
| o arquivo não existe no `HEAD` | inteira: não há o que comparar |

Linha nova no mapa é o caso comum (teste de integração novo, módulo que reaproveita outro), e
ela não custa mais a tela inteira. Nome tirado de `pulos_manuais` pede a rodada inteira: aquele
teste nunca foi provado.

**Mudança só de comentário** (linha que começa com `#`) ou de linha em branco num `.yml`, `.yaml`,
`.toml`, `Makefile` ou `.mk` não conta para o `*_inteira`. A suíte, o build e o lint ainda rodam.

**`pulos_manuais`: o pulo que só uma pessoa resolve.** Aceitar o UAC, digitar o 2FA, usar outro
aparelho: o teste pula em toda rodada, e sem a declaração o portão nunca ficaria verde.

```json
"pulos_manuais": ["TestHostsRealChain"]
```

- O pulo declarado não derruba a etapa nem faz repetir os outros testes, mas **continua sem
  prova**: aparece em toda saída do script e vai para o relatório.
- **Só entra o que exige a pessoa** (`behavior.md`, regra 1, motivo **a**). Pacote, serviço, porta,
  variável, emulador e programa instalado são precondição, e precondição se monta (regra 3).
  Declarar um pulo desses para o portão ficar verde é apagar o teste.
- O nome é comparado, inteiro, com a linha do pulo no log. Runner que só escreve a contagem
  (`1 skipped`) continua saindo com `2`, e a rodada com pulo se repete toda, porque não se sabe
  qual foi: configure o reporter para dizer o nome.

# Quem confere o arquivo

O script, nos dois pontos em que um erro do mapa custaria caro:

- **`auditar`**, rodado por quem gera ou edita o arquivo, sai `1` com a lista de problemas:
  comando cujo programa não existe na máquina; linha de mapa que não casa com nenhum arquivo do
  repo, ou que não leva a nenhum teste que existe; padrão de `*_testes` vazio; arquivo misto em
  `*_inteira`; nome de `pulos_manuais` que não existe no repo; e **teste órfão**, que nenhuma linha
  do mapa alcança. A linha que liga um teste só a ele mesmo
  (`e2e/{x}.spec.ts => e2e/{x}.spec.ts`) não conta: com ela, o teste só roda quando é editado.
  Com `*_alvos`, quem acha os testes é a ferramenta do ecossistema, e não há órfão a apontar.
  A falta de `*_falhas` sai como `aviso`, sem mudar a saída: escreva o comando, a não ser que o log
  do runner não diga o que falhou.
- **`mudanca`** confere os testes **do diff**: teste novo ou alterado que o mapa não alcança deixa
  o portão vermelho (etapa `mapa`), antes da suíte. A correção é a linha que falta no mapa. Órfão
  antigo, fora do diff, não trava a mudança: aparece no `auditar`.

**Como gerar.** Leia o `CLAUDE.md` (a linha `Integração:` de projeto antigo vai para cá e sai de
lá), os scripts, o `Taskfile` ou `Makefile`, a config do runner e a pasta dos testes.

- O alvo do mapa são os specs de cada tela, e os próprios specs de tela também entram no mapa.
- **Arquivo misto não vai para `*_inteira`**, e o `auditar` acusa. O `*_inteira` compara
  arquivos, não trechos: o `Taskfile.yml`, o `Makefile` ou o `package.json` que também guardam as tasks de suíte e de
  integração pediriam a tela inteira a cada teste de integração novo. A dependência entra pelo
  lockfile; as tasks de tela e de build do frontend vão para um arquivo incluído só delas
  (`includes:` no Taskfile, `include` no Makefile), e é ele que entra. O que fica no arquivo misto
  é exercido pelo build inteiro da `mudanca` e pela tela inteira da `versao`. Não há como
  separar (os scripts do `package.json`) → ele fica de fora.
- **Playwright:** o `tela_falhas` do exemplo lê o reporter `list`, que escreve cada falha como
  `  1) [projeto] › arquivo.spec.ts:linha:coluna › título`, com o caminho relativo ao `testDir`
  (daí o `e2e/` na frente), e não escreve nada com `did not run` ou `interrupted` no resumo.
  Confira o caminho num log real da tela (`.git/spec-check/execucoes/*/tela.log`).
- Toda imagem de referência fotografa a moldura (sidebar, cabeçalho)? → o arquivo da moldura vai em
  `tela_inteira` até as imagens serem recortadas. Sem isso, a imagem velha só apareceria na
  release e travaria a versão.
- **Jest:** `integracao_impacto` com `--findRelatedTests {alvos}` e `integracao_alvos` igual a `cat`.
- **Go:** `integracao_alvos` escreve os pacotes cujo `go list -tags=integration -test -deps` inclui
  o pacote de um arquivo alterado. O `go test` só mostra pulado com `-v` ou `-json`: use um deles
  nos comandos, senão o script não vê o pulo. Para o `integracao_falhas`, com `-v`, num arquivo do
  projeto (`"integracao_falhas": "awk -f <arquivo>"`):

  ```awk
  /^--- (FAIL|SKIP): / { t[$3] = 1; if ($2 == "FAIL:") f = 1 }
  /^panic: |\*\*\* Test killed/ { corte = 1 }
  /^(ok|FAIL)[ \t]+[^ \t]/ {
    if ($1 == "FAIL" && (corte || !f)) print $2
    else for (k in t) print $2 "#" k
    split("", t); f = 0; corte = 0
  }
  ```

  Ele escreve `<pacote>#<teste>`, e o pacote inteiro quando um `panic` ou o timeout o cortou. O
  script do `integracao_impacto` separa o `#` e chama `go test <pacote> -run '^<teste>$'`.
- **O alvo é um texto que só os seus comandos leem**, e pode ser mais fino que um arquivo ou pacote.
  Pacote ou spec que leva muitos minutos → o `*_falhas` escreve o **teste**, e o `*_impacto` aceita
  os dois: sem isso, uma falha de 0,1 s repete o pacote de uma hora.
- **Comando que para na primeira falha corta a rodada.** Task com dois `go test` em sequência, laço
  com `|| exit 1`: o que vinha depois **não rodou**, e o `*_falhas` que só lista a falha o daria como
  provado. Faça o comando rodar tudo e falhar no fim (guarde o código de saída de cada parte), ou
  faça o `*_falhas` escrever também o que não aparece no log.
- **Dusk:** `php artisan dusk {alvos}`, com o mapa apontando os arquivos de `tests/Browser/`.
- **.NET** (WPF, WinForms, WinUI, MAUI, ASP.NET): o alvo é a **pasta** do projeto de teste, e o
  `dotnet test` aceita um projeto por vez, então o comando por impacto é um laço:

  ```json
  {
    "suite": "DOTNET_CLI_UI_LANGUAGE=en dotnet test",
    "build": "dotnet build",
    "lint": "dotnet format --verify-no-changes",
    "integracao": "DOTNET_CLI_UI_LANGUAGE=en dotnet test --filter Category=Integration",
    "integracao_impacto": "r=0; for p in {alvos}; do DOTNET_CLI_UI_LANGUAGE=en dotnet test \"$p\" --filter Category=Integration || r=1; done; exit $r",
    "integracao_mapa": ["src/{x}/ => tests/{x}.Tests/", "tests/{x}.Tests/ => tests/{x}.Tests/"],
    "integracao_testes": ["tests/*.Tests/**"],
    "integracao_inteira": ["Directory.Build.props", "Directory.Packages.props", "*.sln", "global.json"]
  }
  ```

  Os nomes de pasta e a categoria vêm do repo, não deste exemplo. O `DOTNET_CLI_UI_LANGUAGE=en`
  deixa a saída em inglês (`Skipped:`), que é o que o script reconhece como pulado; em
  português ela sai traduzida e o pulo passaria despercebido. Teste de tela com FlaUI é um
  projeto de teste como outro qualquer: entra em `tela`, `tela_impacto` e `tela_mapa` do mesmo
  jeito.
- **Delphi** (DUnitX): não há como achar os testes de uma unit, então fica só o comando inteiro,
  o que compila e roda o projeto de teste, tirado do script de build do repo. Falha é saída
  diferente de 0; confira se a saída do runner diz os ignorados num formato que o script
  reconhece (`N skipped`, `Skipped: N`) e, se não, configure o logger para isso.

Não há como achar os alvos → deixe só o comando inteiro.

Gravou ou editou o arquivo → `check.sh auditar` até sair `0`.

# Entrada

$ARGUMENTS
