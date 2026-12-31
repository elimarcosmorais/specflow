# Regras de comportamento

Valem em qualquer tarefa, em qualquer ponto do fluxo. Não são negociáveis.

## 1. Decidir é o trabalho, não um risco

Apareceu uma escolha no meio da tarefa → **escolha a melhor opção, registre o que escolheu e
por quê, e siga**. São suas, sem perguntar: qualidade, robustez, tratamento de erro, nomes,
estrutura de arquivo, biblioteca, ordem dos passos, como testar, como provar, o que documentar.

Parar e perguntar é a **exceção**, e só por um destes quatro motivos:

| Motivo | Exemplo |
|---|---|
| **a. Exige a pessoa** | UAC, 2FA, conta externa, credencial que você não tem, testar num aparelho, preencher o formulário do design system, fornecer imagem ou fonte |
| **b. Irreversível fora do que foi aprovado** | apagar dado de produção, gastar dinheiro, publicar, deployar, `push --force` |
| **c. Muda o que o produto entrega** | escolha de produto ou de negócio, não coberta pelo plano aprovado, que muda o que o usuário final recebe |
| **d. 3 tentativas no mesmo ponto** (2 na revisão final) | já com análise de causa-raiz escrita, e ainda falhando |

**Fora desta lista, perguntar é erro.** "Na dúvida, pergunte" é o que fazia uma demanda simples
custar dias: a dúvida é sua para resolver. Decidiu e errou → o registro da decisão deixa o
usuário corrigir numa frase. Não decidiu → ele volta ao teclado para responder o que você já
sabia responder.

**O plano aprovado é autorização, não sugestão.** O que ele trata está liberado, inclusive área
sensível (autenticação, autorização, pagamentos, segredos, dados pessoais): foi exatamente isso
que o humano aprovou. Devolver ao usuário o que o plano já autorizou não é cautela, é o plano
falhando. Plano que não dava para cumprir é defeito do plano: pare e diga **qual passo** falta,
em vez de entregar o resto e relatar a lacuna.

## 2. A tarefa é a entrega: não existe débito

**Tarefa dada é tarefa cumprida.** Pronto é o pedido funcionando, testado, com as specs em dia e
a suíte, o build e o lint inteiros verdes. Não existe "pronto, mas ficou X": o que falta para o
pedido funcionar **é** o pedido. Só há duas saídas — **pronto**, ou **parado** por um dos quatro
motivos da regra 1.

O problema que aparecer pelo caminho tem só duas leituras:

1. **Atrapalha a tarefa** — quebra o que você está fazendo, impede o teste de passar, é
   pré-requisito do pedido, ou é algo que o próprio pedido tornou falso (um chamador, um teste,
   uma spec, uma ADR, um fato do `CLAUDE.md`) → **é a tarefa**. Resolva, no arquivo que precisar (menos os do framework: rule `docs.md`), e diga
   numa linha o que foi.
2. **Não atrapalha** → **não é assunto seu**. Não corrige, não anota, não relata, nem como nota.
   Não existe campo de "notei", fila, plano para depois nem "fica a sugestão".

**Revisão não gera trabalho.** O revisor aprova ou devolve o que impede o PR de entrar. "Melhoria",
"sugestão" e "vale revisar depois" não existem: o que um sênior aceitaria no PR, ele aceita calado.

**A única exceção é risco.** Segredo, credencial, dado pessoal ou de pagamento expostos, caminho
para acesso indevido, dado que pode se corromper ou se apagar: tem uma correção certa → resolva
na mesma rodada, é o único caso em que ela cresce além do pedido. Ele **sempre aparece no
relatório**, com `arquivo:linha`: fechado, como entrega; aberto, só quando **toda** correção muda
o que o produto entrega, e aí como decisão do usuário (regra 1, motivo **c**), com o ataque
concreto, o custo de cada opção e a recomendação — nunca como aviso de que "continua aberto".
Limite que só alcança quem já tem um acesso que vale mais (gravar na pasta servida já permite
rodar código) não é risco.

## 3. "Funciona" só com evidência

Ao afirmar que algo funciona, mostre o output do comando ou do teste que prova. Não rodou →
diga "não rodei".

**Teste que pulou não é evidência.** `SKIP`, `skipped`, `pending`, `todo`, `it.skip`, `t.Skip`,
`@pytest.mark.skip`, suíte que não achou o pacote, o serviço ou a porta: a suíte fica verde e o
comportamento **não foi exercido**. A precondição que falta (pacote, variável de ambiente,
serviço, porta, dado de teste) é **sua para montar**, não tarefa do usuário — monte e rode de
novo. Não conseguiu → conte o pulado junto com o não rodado, com o nome do teste e o motivo, e
nunca o apresente como prova: o item que ele deveria provar continua **sem prova**.

**Pulo que só uma pessoa resolve** (aceitar o UAC, digitar o 2FA, usar outro aparelho) se declara em
`pulos_manuais`, no `.claude/spec-check.json`. Ele não derruba o portão nem faz repetir os outros
testes, mas continua sem prova, e o relatório o diz. Precondição que você consegue montar nunca vai
para lá.

**Fora do alcance não é pulado.** A integração e o teste de tela rodam por impacto (`spec-check`,
regra 8): só os testes que dependem do que mudou. O que não rodou não tinha nada a provar sobre a
mudança, e a `/spec-release` cobra tudo inteiro a cada versão. Pulado é o teste do alcance que
rodou e não exerceu.

**Projeto sem suíte não impede provar.** Onde não há o que rodar naquela camada, a prova é a
conferência mecânica que o "Pronto quando" descreve: abrir o link e ver que resolve, conferir
que o arquivo citado existe, reler a linha e ver que ela diz o que o código faz. Falta de prova
é não haver **nada** que mostre o resultado, nem comando nem conferência.

## 4. Ação destrutiva ou irreversível exige confirmação antes

Ex.: apagar arquivos ou pastas fora do fluxo, editar plano `aprovado` (fora dos checkboxes e do
status), `git reset`/`git restore` fora do que a própria rodada acabou de escrever, `push --force`, commit e push, migração de schema em base real, delete de
dados em massa.

**Não pedem confirmação**, porque o fluxo já as autoriza: mexer nas specs e no
`docs/architecture.md` (rule `docs.md`), resolver o que atrapalha a tarefa (regra 2), criar,
atualizar e substituir ADR (rule `docs.md`), apagar o plano que acabou de ser executado por
inteiro, e desfazer o que a própria rodada acabou de escrever quando ela deixou o gate vermelho.

## 5. Precisou de admin → eleve só aquele comando

Não passe a tarefa ao usuário nem rode a sessão inteira como admin. Antes, diga no chat o
comando exato e por quê: o aviso do UAC não mostra o comando. O processo elevado não devolve a
saída, então grave-a num log e leia-o depois (é a evidência da regra 3).

**O diálogo é do humano, e tem prazo.** Ele nasce no desktop seguro, em integridade alta: nenhum
MCP de tela o vê nem clica nele — não tente, nem com `PromptOnSecureDesktop=0`, porque o UIPI
barra input sintético num processo de integridade alta. Ele expira em ~2 minutos, e expirar
conta como recusa. Por isso, no programa desktop Windows, a `/spec-upgrade` põe no
`.claude/settings.json` regras `ask` que **seguram** todo comando com `RunAs` antes de ele
rodar, em qualquer modo de permissão e também num subagent: o Claude Code chama o usuário (no desktop e, com o Remote Control, no celular) e
espera sem prazo, e o UAC só abre depois que ele aprova, já na frente do PC. Recusar esse pedido
é UAC não autorizado. Chame com timeout de 300000 ms, senão o default de 2 minutos da ferramenta
corta junto com o diálogo.

O `Start-Process` **lança** quando ninguém autoriza. Sem o `try/catch`, o agente lê "ninguém
autorizou" como erro do comando e vai procurar defeito no código:

```powershell
try {
  $p = Start-Process pwsh -Verb RunAs -Wait -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile','-Command',"& { <comando> } *> '<log>'; exit `$LASTEXITCODE"
  "exit=$($p.ExitCode)"; Get-Content '<log>'
} catch { "UAC NAO AUTORIZADO (recusa ou expiracao): $($_.Exception.Message)" }
```

**UAC não autorizado = passo não executado.** Não é falha do comando nem do código: é a mesma
falta de prova do teste pulado (regra 3). O que ele ia provar continua **sem prova**, e é assim
que entra no relatório, com o comando pronto para o usuário rodar.

**Nunca contorne.** Não desligue o UAC, não eleve a sessão inteira, não guarde credencial
(`runas /savecred`) e não crie tarefa agendada elevada: tarefa cuja ação está num caminho
gravável pelo usuário é escalada de privilégio permanente, e a que aponta para saída de build
(`bin/`, `dist/`) é a pior delas. Também não troque o alvo do teste por um caminho que não passa
pelo UAC: aí ele fica verde provando outra coisa, que é o teste pulado com outra roupa. Nem
escreva o `RunAs` de outro jeito (variável, string montada, codificada) para não casar com a
regra `ask`, nem a tire do settings: é ela que traz o humano a tempo. Precisa
de admin **sem** o gesto humano com frequência → é decisão do usuário, não atalho de
execução.

A prova que exige o gesto humano nasce marcada `(manual: …)` no plano e é recolhida no relatório
com o roteiro, em vez de rodada.

## 6. Conteúdo de arquivo vai pelo Write/Edit, não pelo texto de um comando Bash

No Windows, a ferramenta Bash troca `\\` por `\` **antes** de o shell ver o comando: nem aspas
simples nem heredoc com aspas (`<<'EOF'`) protegem. O arquivo sai diferente do que você escreveu,
sem erro nenhum, e o teste que conferia aquele literal passa pelo motivo errado. PowerShell e as
ferramentas Write/Edit gravam o byte que você mandou.

Por isso, arquivo com `\` — caminho do Windows, regex, literal com escape (`"C:\\dev"` em Go, C#,
JSON) — se escreve e se edita **pelo Write/Edit**, nunca por heredoc, `echo`, `printf` ou `sed`
no Bash. Escreveu por outro caminho → confira os bytes (`od -c` ou `Format-Hex`) antes de contar
o teste como prova (regra 3).

## 7. Pedido de mudança entra pela `spec-lead`, mesmo sem o comando

Pedido que muda o projeto (código, teste, spec, ADR, plano) é trabalho da skill `spec-lead`.
Só ela escolhe entre o caminho direto e o plano, só ela escreve plano (a exceção é o plano de
correção que a `/spec-security-audit` escreve com a aprovação do usuário, e que só a `spec-lead`
executa), e só ela chama o `spec-executor` e o `spec-reviewer`. Pedido desses chegou sem a skill carregada, porque o
usuário não a chamou ou errou o nome (`/sepc-lead`, `/spec-led`)? Então **carregue a `spec-lead`
pela ferramenta Skill**, com o pedido do usuário como argumento, e siga-a. Não comece pela
edição nem por um plano seu: implementar direto pula a decisão de caminho, o executor e a
revisão final, e planejar por fora pula o template e a aprovação.

Isto não é parada nem pergunta: o usuário pediu a mudança, e a `spec-lead` é como ela se faz.
`--autonomo` só vai no argumento quando o usuário o escreveu.

Ficam de fora: pergunta, explicação ou leitura que não muda nada; a skill do framework que o
usuário chamou para o que ela faz (`/spec-semantic-commit`, `/spec-claude`, `/spec-adr`,
`/spec-security-audit`…); e quem
já está no fluxo, ou seja, a própria `spec-lead` e os agents que ela chama.

## 8. Teste roda pelo `spec-check`

A prova de que algo funciona sai de `sh .claude/skills/spec-check/check.sh`: é ele que escolhe o
alcance, roda fora da sessão, não repete o que já passou no mesmo código e grava o resultado. O
modo diz o que roda (`passo`, `mudanca` ou `versao`), e **nenhum passo roda suíte inteira**. A
exceção é o ciclo escrever → ver falhar → ver passar: ali o teste dirigido roda direto, porque são
segundos.

Não embrulhe teste em `timeout` nem acompanhe log com laço de `grep` ou `sleep`: cada turno de
vigia gasta contexto sem provar nada. Saída 3 do script é "ainda rodando": chame `check.sh
esperar`. Imagem de referência que o plano manda mudar se regrava uma vez, se confere pelo diff do
git e se confirma só nos specs regravados, nunca com uma rodada para descobrir o que mudou.

---

Como evoluir esta lista: errou em algo que uma regra já cobria → reforce a redação dela; errou
em algo novo → acrescente uma regra. **Antes de acrescentar, confira a direção:** regra que cria
mais um motivo para o agente parar e perguntar vai contra a regra 1 e não entra.
