#!/bin/sh
# spec-check: o portão de testes do SpecFlow. Decide o que rodar, roda fora da sessão do modelo,
# guarda o que passou pelo hash do código e grava o resultado. Documentação: SKILL.md, ao lado.
#
# Uso:
#   sh check.sh passo '<comando de teste>' ['<comando>' ...]   testes do passo, build e lint
#   sh check.sh mudanca                                        suíte, build, lint; integração e tela por impacto
#   sh check.sh versao                                         tudo inteiro; integração e tela já provadas neste código há menos de 24 h não se repetem
#   sh check.sh esperar                                        continua esperando a execução em andamento
#                                                              (SPEC_CHECK_ESPERA=0: até o fim, em segundo plano)
#   sh check.sh auditar                                        confere o spec-check.json com o repo
#
# Saída: 0 verde · 1 vermelho · 2 verde com teste pulado · 3 ainda rodando · 4 erro de uso ou config
set -u

ESPERA=${SPEC_CHECK_ESPERA:-540}
CONFIG=.claude/spec-check.json
# Na versao, integração e tela que passaram inteiras neste mesmo código há menos disto (em segundos)
# não se repetem. O limite existe porque o ambiente muda sem mudar o código.
VALIDADE=86400
TAB=$(printf '\t')

case $0 in
  /* | ?:*) self=$0 ;;
  *) self=$PWD/$0 ;;
esac

raiz=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "spec-check: fora de um repositório git" >&2
  exit 4
}
cd "$raiz" || exit 4
base=$(git rev-parse --absolute-git-dir)/spec-check
mkdir -p "$base/cache" "$base/execucoes"

uso() {
  sed -n '5,11p' "$self" | sed 's/^# *//' >&2
  exit 4
}

# Lê o JSON plano da config (só texto e lista de textos) e escreve "chave<TAB>valor" por linha.
ler_config() { # [arquivo]
  arq_json=${1:-$CONFIG}
  awk '
    function erro(m) { print "#ERRO\t" m; exit 1 }
    function ch() { return substr(texto, i, 1) }
    function pula(  c) {
      while (i <= n) {
        c = ch()
        if (c == " " || c == "\n" || c == "\t" || c == "\r") i++
        else break
      }
    }
    function str(  s, c) {
      i++
      s = ""
      while (i <= n) {
        c = ch()
        i++
        if (c == "\"") return s
        if (c == "\\") {
          c = ch()
          i++
          if (c == "n" || c == "t") c = " "
        }
        s = s c
      }
      erro("texto sem fechar")
    }
    { texto = texto $0 "\n" }
    END {
      n = length(texto)
      i = index(texto, "{")
      if (!i) erro("sem objeto JSON")
      i++
      while (1) {
        pula()
        c = ch()
        if (c == "}") break
        if (c == ",") { i++; continue }
        if (c != "\"") erro("esperava o nome de uma chave")
        k = str()
        pula()
        if (ch() != ":") erro("faltou : depois de " k)
        i++
        pula()
        c = ch()
        if (c == "\"") {
          print k "\t" str()
        } else if (c == "[") {
          i++
          while (1) {
            pula()
            c = ch()
            if (c == "]") { i++; break }
            if (c == ",") { i++; continue }
            if (c != "\"") erro(k " aceita só uma lista de textos")
            print k "\t" str()
          }
        } else {
          erro(k " aceita só texto ou lista de textos")
        }
      }
    }
  ' "$arq_json"
}

cfg() { # <chave> [config lida]
  awk -F'\t' -v k="$1" '$1 == k { print substr($0, length(k) + 2) }' "${2:-$dir/config}"
}

validar_config() {
  if grep -q '^#ERRO' "$dir/config"; then
    echo "spec-check: $CONFIG: $(grep '^#ERRO' "$dir/config" | cut -f2)" >&2
    exit 4
  fi
  while IFS= read -r linha; do
    chave=${linha%%"$(printf '\t')"*}
    valor=${linha#*"$(printf '\t')"}
    case $chave in
      suite | build | lint | integracao | tela) ;;
      integracao_alvos | tela_alvos | integracao_inteira | tela_inteira) ;;
      integracao_falhas | tela_falhas) ;;
      integracao_testes | tela_testes) ;;
      pulos_manuais)
        [ -n "$valor" ] || {
          echo "spec-check: $CONFIG: pulos_manuais tem um nome vazio" >&2
          exit 4
        }
        ;;
      integracao_impacto | tela_impacto)
        case $valor in
          *'{alvos}'*) ;;
          *)
            echo "spec-check: $CONFIG: $chave precisa de {alvos}" >&2
            exit 4
            ;;
        esac
        ;;
      integracao_mapa | tela_mapa)
        case $valor in
          *' => '*) ;;
          *)
            echo "spec-check: $CONFIG: $chave: use 'padrão => alvo', recebi: $valor" >&2
            exit 4
            ;;
        esac
        ;;
      *)
        echo "spec-check: $CONFIG: chave desconhecida: $chave" >&2
        exit 4
        ;;
    esac
  done < "$dir/config"
}

# O código como está agora, com o que ainda não está em stage: "<hash> <árvore>". O hash é a chave do
# cache e ignora a documentação (marcar um checkbox no plano não muda o que o teste provou); a
# árvore é um objeto do git, para saber depois o que mudou desde esta rodada. Usa um índice
# temporário: o stage fica intacto.
arvore_atual() {
  idx="$base/index.$$"
  real=$(git rev-parse --git-path index)
  # -p: o git compara a data do índice com a do arquivo para achar a edição do mesmo segundo e tamanho.
  [ -f "$real" ] && cp -p "$real" "$idx"
  if GIT_INDEX_FILE=$idx git add -A . 2>/dev/null; then
    h=$(GIT_INDEX_FILE=$idx git -c core.quotepath=off ls-files -s \
      | grep -Ev '	docs/|\.md$' \
      | git hash-object --stdin)
    t=$(GIT_INDEX_FILE=$idx git write-tree 2>/dev/null)
    printf '%s %s\n' "$h" "$t"
  fi
  rm -f "$idx" "$idx.lock"
}

registrar() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >> "$dir/etapas"
}

# Os pulos do <arquivo> que não estão em pulos_manuais (os que exigem uma pessoa).
pulos_novos() { # <arquivo de pulos>
  cfg pulos_manuais > "$dir/manuais"
  if [ -s "$dir/manuais" ]; then
    grep -Fvw -f "$dir/manuais" "$1"
  else
    cat "$1"
  fi
}

etapa() { # <nome> <comando> <alcance>
  nome=$1
  comando=$2
  alcance=$3
  log="$dir/$nome.log"
  chave=$(printf '%s\n%s\n' "$arvore" "$comando" | git hash-object --stdin)
  if [ "$usa_cache" = 1 ] && [ -f "$base/cache/$chave" ]; then
    registrar "$nome" cache 0 "$alcance" "" "$comando"
    return 0
  fi
  if [ "$modo" = versao ] && [ -n "$arvore" ] && [ -s "$base/cache/$chave" ]; then
    case $nome in
      integracao | tela)
        if [ $(($(date +%s) - $(cat "$base/cache/$chave"))) -lt "$VALIDADE" ]; then
          registrar "$nome" cache 0 "$alcance: passou neste código há menos de 24 h" "" "$comando"
          return 0
        fi
        ;;
    esac
  fi
  inicio=$(date +%s)
  sh -c "$comando" > "$log" 2>&1 < /dev/null
  rc=$?
  dur=$(($(date +%s) - inicio))
  grep -En '(^|[^0-9])[1-9][0-9]* ([Ss]kipped|[Pp]ending|[Tt]odo)([^a-z]|$)|--- SKIP|[Ss]kipped:[[:space:]]*[1-9]|(^|[^A-Za-z])SKIPPED([^A-Za-z]|$)' "$log" > "$dir/$nome.pulos"
  # O pulo manual fica no resultado, mas não derruba a etapa.
  pulos_novos "$dir/$nome.pulos" > "$dir/$nome.pulos-novos"
  if [ "$rc" -ne 0 ]; then
    geral=vermelho
    registrar "$nome" falhou "$dur" "$alcance" "$log" "$comando"
    return 1
  fi
  if [ -s "$dir/$nome.pulos-novos" ]; then
    [ "$geral" = vermelho ] || geral=pulou
    registrar "$nome" pulou "$dur" "$alcance" "$log" "$comando"
    return 1
  fi
  if [ -n "$arvore" ]; then
    date +%s > "$base/cache/$chave"
  fi
  registrar "$nome" ok "$dur" "$alcance" "$log" "$comando"
  return 0
}

regex_de() {
  printf '%s\n' "$1" | sed -E \
    -e 's/[.+?()|^$]/\\&/g' \
    -e 's/\*\*/@@DUAS@@/g' \
    -e 's/\*/[^\/]*/g' \
    -e 's/@@DUAS@@/.*/g' \
    -e 's/\{x\}/([^\/]+)/g' \
    -e 's/\/$/\/.*/'
}

alvos_do_mapa() { # <tipo> <arquivo com a lista> [config lida]
  cfg "$1_mapa" "${3:-}" | while IFS= read -r m; do
    re=$(regex_de "${m%% => *}")
    destino=$(printf '%s' "${m#* => }" | sed -e 's/[&#\\]/\\&/g' -e 's/{x}/\\1/g')
    sed -nE "s#^$re\$#$destino#p" "$2"
  done | sort -u | while IFS= read -r g; do
    for f in $g; do
      [ -e "$f" ] && printf '%s\n' "$f"
    done
  done
}

lista_repo() {
  {
    git -c core.quotepath=off ls-files
    git -c core.quotepath=off ls-files -o --exclude-standard
  } | tr -d '\r' | sort -u
}

# Lê linhas do mapa na entrada e escreve "alvo<TAB>origem" para cada arquivo do <arquivo> que casa.
pares_do_mapa() { # <arquivo com a lista>
  while IFS= read -r m; do
    re=$(regex_de "${m%% => *}")
    destino=$(printf '%s' "${m#* => }" | sed -e 's/[&#\\]/\\&/g' -e 's/{x}/\\2/g')
    sed -nE "s#^($re)\$#$destino$TAB\\1#p" "$1"
  done
}

# Testes (arquivo ou pasta) que algum arquivo do repo alcança pelo mapa. Origem que é o próprio
# alvo, ou está dentro dele, não conta: com a linha e2e/{x}.spec.ts => e2e/{x}.spec.ts, ou
# tests/{x}.Tests/ => tests/{x}.Tests/, o teste só roda quando é editado.
alcancados() { # <tipo>
  cfg "$1_mapa" | pares_do_mapa "$dir/repo" | sort -u > "$dir/pares-$1"
  cut -f1 "$dir/pares-$1" | sort -u | while IFS= read -r alvo; do
    for f in $alvo; do
      [ -e "$f" ] || continue
      f=${f%/}
      awk -F'\t' -v a="$alvo" -v f="$f" '
        $1 == a && $2 != f && index($2, f "/") != 1 { achou = 1; exit }
        END { exit !achou }
      ' "$dir/pares-$1" && printf '%s\n' "$f"
    done
  done | sort -u
}

# Testes da lista que nenhuma linha do mapa alcança. Com *_alvos, quem acha os testes é a
# ferramenta do ecossistema (go list, --findRelatedTests), e não há órfão a apontar.
orfaos() { # <tipo> <arquivo com a lista>
  [ -n "$(cfg "$1_testes")" ] || return 0
  [ -z "$(cfg "$1_alvos")" ] || return 0
  cfg "$1_testes" | while IFS= read -r p; do
    grep -E "^$(regex_de "$p")\$" "$2"
  done | sort -u | while IFS= read -r f; do
    [ -e "$f" ] && printf '%s\n' "$f"
  done > "$dir/orfaos-$1.candidatos"
  [ -s "$dir/orfaos-$1.candidatos" ] || return 0
  alcancados "$1" > "$dir/orfaos-$1.alcancados"
  # Alcançado é o próprio arquivo ou uma pasta acima dele (o projeto de teste no .NET).
  awk '
    NR == FNR { a[$0] = 1; next }
    {
      ok = ($0 in a)
      p = $0
      while (!ok && sub(/\/[^\/]*$/, "", p)) if (p in a) ok = 1
      if (!ok) print
    }
  ' "$dir/orfaos-$1.alcancados" "$dir/orfaos-$1.candidatos"
}

auditar() {
  lista_repo > "$dir/repo"
  problemas="$dir/problemas"
  : > "$problemas"
  for chave in suite build lint integracao tela integracao_impacto tela_impacto integracao_alvos tela_alvos integracao_falhas tela_falhas; do
    c=$(cfg "$chave")
    [ -n "$c" ] || continue
    prog=$(printf '%s\n' "$c" | awk '{ for (i = 1; i <= NF; i++) if ($i !~ /^[A-Za-z_][A-Za-z0-9_]*=/) { print $i; exit } }')
    [ -n "$prog" ] || continue
    command -v "$prog" > /dev/null 2>&1 \
      || echo "$chave: o comando '$prog' não existe nesta máquina" >> "$problemas"
  done
  for tipo in integracao tela; do
    cfg "${tipo}_mapa" | while IFS= read -r m; do
      if ! grep -Eq "^$(regex_de "${m%% => *}")\$" "$dir/repo"; then
        echo "${tipo}_mapa: '$m' não casa com nenhum arquivo do repo"
        continue
      fi
      existe=$(printf '%s\n' "$m" | pares_do_mapa "$dir/repo" | cut -f1 | sort -u | while IFS= read -r g; do
        for f in $g; do
          if [ -e "$f" ]; then
            echo sim
            break 2
          fi
        done
      done)
      [ -n "$existe" ] || echo "${tipo}_mapa: '$m' não leva a nenhum teste que existe"
    done >> "$problemas"
    cfg "${tipo}_testes" | while IFS= read -r p; do
      grep -Eq "^$(regex_de "$p")\$" "$dir/repo" \
        || echo "${tipo}_testes: '$p' não casa com nenhum arquivo do repo"
    done >> "$problemas"
    orfaos "$tipo" "$dir/repo" | sed "s/^/${tipo}: nenhuma linha do mapa alcança /" >> "$problemas"
  done
  for tipo in integracao tela; do
    cfg "${tipo}_inteira" | grep -E '(^|/)(Taskfile\.ya?ml|Makefile|package\.json)$' \
      | sed "s/^/${tipo}_inteira: arquivo misto pede a rodada inteira por qualquer task: /" >> "$problemas"
    [ -n "$(cfg "${tipo}_impacto")" ] && [ -z "$(cfg "${tipo}_falhas")" ] \
      && echo "aviso: falta ${tipo}_falhas: a rodada que falhar se repete toda"
  done
  cfg pulos_manuais | while IFS= read -r p; do
    git grep -qwF --untracked -e "$p" -- . ":!$CONFIG" || echo "pulos_manuais: '$p' não existe no repo"
  done >> "$problemas"
  if [ -s "$problemas" ]; then
    echo "spec-check auditar: $(wc -l < "$problemas" | tr -d ' ') problema(s) em $CONFIG"
    sed 's/^/  - /' "$problemas"
    return 1
  fi
  echo "spec-check auditar: ok ($CONFIG confere com o repo)"
  return 0
}

# A config de <ref> (HEAD, ou a árvore da rodada anterior) quando o spec-check.json está na lista,
# já lida: escreve o caminho dela, nada quando ele não está na lista, ou INTEIRA quando não há versão
# anterior legível para comparar.
config_antiga() { # <arquivo com a lista> <ref>
  grep -qxF "$CONFIG" "$1" || return 0
  arq="$dir/config-antiga-$(printf '%s' "$2" | tr -c 'A-Za-z0-9' _)"
  if [ ! -f "$arq" ]; then
    if git show "$2:$CONFIG" > "$arq.json" 2> /dev/null \
      && ler_config "$arq.json" > "$arq.tmp" && ! grep -q '^#ERRO' "$arq.tmp"; then
      mv "$arq.tmp" "$arq"
    else
      echo INTEIRA > "$arq"
    fi
  fi
  if grep -qx INTEIRA "$arq"; then echo INTEIRA; else printf '%s\n' "$arq"; fi
}

# Alvos que uma lista de arquivos alcança: o mapa e o *_alvos. Um por linha, em ordem. Com o
# spec-check.json mexido desde <ref>, valem o antigo e o novo juntos: a linha apagada ou estreitada
# não esconde o teste que alcançava, e a linha nova já leva ao teste dela.
alvos_de() { # <tipo> <arquivo com a lista> [ref]
  ant=
  [ -n "${3:-}" ] && ant=$(config_antiga "$2" "$3")
  [ "$ant" = INTEIRA ] && ant=
  {
    alvos_do_mapa "$1" "$2"
    [ -n "$ant" ] && alvos_do_mapa "$1" "$2" "$ant"
    comando_alvos=$(cfg "$1_alvos")
    if [ -n "$comando_alvos" ] && [ -s "$2" ]; then
      sh -c "$comando_alvos" < "$2"
    fi
    if [ -n "$ant" ] && [ -s "$2" ]; then
      c=$(cfg "$1_alvos" "$ant")
      [ -n "$c" ] && [ "$c" != "$comando_alvos" ] && sh -c "$c" < "$2"
    fi
  } | tr -d '\r' | sed '/^$/d' | LC_ALL=C sort -u
}

# Mudança só de comentário (linha que começa com #) ou de linha em branco, nos formatos em que isso
# nunca muda o que o arquivo faz: não pede a rodada inteira. Comentário no fim da linha conta como
# mudança.
sem_comentario() {
  tr -d '\r' | grep -Ev '^[[:space:]]*(#|$)'
}

so_comentario() { # <arquivo> <ref>
  case ${1##*/} in
    *.yml | *.yaml | *.toml | Makefile | *.mk) ;;
    *) return 1 ;;
  esac
  [ -n "$arvore_obj" ] || return 1
  git cat-file -e "$2:$1" 2> /dev/null && git cat-file -e "$arvore_obj:$1" 2> /dev/null || return 1
  [ "$(git show "$2:$1" | sem_comentario)" = "$(git show "$arvore_obj:$1" | sem_comentario)" ]
}

# O primeiro arquivo da lista que pede o comando inteiro, ou nada. O spec-check.json na lista se
# compara com o de <ref>, chave por chave: só o comando do próprio tipo mudado (o inteiro ou o por
# impacto) pede a rodada inteira, como a config do runner. Mapa, *_alvos e *_inteira mudados somam
# o antigo ao novo (alvos_de); as chaves do outro tipo não contam.
motivo_inteira() { # <tipo> <arquivo com a lista> <ref>
  ant=$(config_antiga "$2" "$3")
  if [ "$ant" = INTEIRA ]; then
    printf '%s (sem versão anterior para comparar)\n' "$CONFIG"
    return
  fi
  if [ -n "$ant" ]; then
    for k in "$1" "$1_impacto"; do
      if [ "$(cfg "$k")" != "$(cfg "$k" "$ant")" ]; then
        printf '%s: %s mudou\n' "$CONFIG" "$k"
        return
      fi
    done
    # Pulo que deixou de ser manual não tem prova nenhuma, e o estado o deu como resolvido.
    k=$(cfg pulos_manuais "$ant" | while IFS= read -r p; do
      cfg pulos_manuais | grep -qxF -e "$p" || { printf '%s\n' "$p"; break; }
    done)
    if [ -n "$k" ]; then
      printf '%s: %s saiu de pulos_manuais\n' "$CONFIG" "$k"
      return
    fi
  fi
  {
    cfg "$1_inteira"
    [ -n "$ant" ] && cfg "$1_inteira" "$ant"
  } | LC_ALL=C sort -u | while IFS= read -r p; do
    achou=$(grep -E "^$(regex_de "$p")\$" "$2" | while IFS= read -r f; do
      so_comentario "$f" "$3" && continue
      printf '%s\n' "$f"
      break
    done)
    [ -n "$achou" ] && {
      printf '%s\n' "$achou"
      break
    }
  done
}

# Estado da última rodada da mudança, por tipo, em $base/estado-<tipo>/: a árvore em que rodou, a
# cobertura (o que rodou nela, ou INTEIRA) e as falhas (nada, ou tudo o que rodou na rodada que não
# ficou verde, com o log dela e os pulos). O que falhou de verdade sai do log só na rodada seguinte
# (falhas_do_estado). O que estava na cobertura e não falhou está provado naquela árvore; a rodada
# seguinte só repete o que falhou e o que o código mudou desde então.
estado_valido() { # <tipo>
  e="$base/estado-$1"
  [ -n "$arvore_obj" ] && [ -s "$e/arvore" ] && [ -f "$e/cobertura" ] && [ -f "$e/falhas" ] \
    && git cat-file -e "$(cat "$e/arvore")^{tree}" 2>/dev/null
}

# O que repetir da rodada que não ficou verde: o que o *_falhas lê do log dela, ou tudo o que rodou.
# Com pulo, o comando só vale se também o escreve: sem as linhas do pulo, a lista tem de mudar.
falhas_do_estado() { # <tipo>
  e="$base/estado-$1"
  c=$(cfg "$1_falhas")
  if [ -f "$e/pulos" ]; then
    pulos_novos "$e/pulos" > "$dir/pulos-$1"
    # Só tinha pulado, e o pulo foi declarado manual depois da rodada: não falta repetir nada.
    [ "$(cat "$e/resultado")" = "pulou teste" ] && [ ! -s "$dir/pulos-$1" ] && return
  fi
  if [ -n "$c" ] && [ -s "$e/log" ] && [ -f "$(cat "$e/log")" ]; then
    l=$(cat "$e/log")
    sh -c "$c" < "$l" 2> /dev/null | tr -d '\r' | sed '/^$/d' | LC_ALL=C sort -u > "$dir/lidas-$1"
    if [ -s "$dir/lidas-$1" ] && [ -s "$dir/pulos-$1" ]; then
      cut -d: -f1 "$dir/pulos-$1" | sed 's/$/d/' > "$dir/sem-pulos-$1.sed"
      sed -f "$dir/sem-pulos-$1.sed" "$l" | sh -c "$c" 2> /dev/null | tr -d '\r' | sed '/^$/d' \
        | LC_ALL=C sort -u > "$dir/lidas-sem-pulos-$1"
      cmp -s "$dir/lidas-$1" "$dir/lidas-sem-pulos-$1" && : > "$dir/lidas-$1"
    fi
    if [ -s "$dir/lidas-$1" ]; then
      cat "$dir/lidas-$1"
      return
    fi
  fi
  cat "$e/falhas"
}

resolver() { # <tipo> → define cmd_final, alcance e usou_estado; os alvos ficam em $dir/alvos-<tipo>
  cmd_final=
  usou_estado=0
  inteiro=$(cfg "$1")
  impacto=$(cfg "$1_impacto")
  if [ -z "$inteiro" ]; then
    alcance=n/a
    return
  fi
  if [ "$modo" = versao ]; then
    cmd_final=$inteiro
    alcance=inteira
    return
  fi
  if [ -z "$impacto" ]; then
    cmd_final=$inteiro
    alcance="inteira: sem por impacto"
    return
  fi
  rm -f "$base/pendente-$1" # formato antigo do estado
  e="$base/estado-$1"
  sufixo=
  motivo=$(motivo_inteira "$1" "$dir/arquivos" HEAD)
  if [ -z "$motivo" ]; then
    alvos_de "$1" "$dir/arquivos" HEAD > "$dir/alvos-$1"
  else
    : > "$dir/alvos-$1"
  fi
  if estado_valido "$1"; then
    usou_estado=1
    sufixo=" (o resto passou na rodada anterior)"
    falhas_do_estado "$1" > "$dir/falhas-$1"
    if grep -qx INTEIRA "$dir/falhas-$1"; then
      cmd_final=$inteiro
      alcance="inteira: a rodada anterior $(cat "$e/resultado" 2> /dev/null || echo falhou)"
      if [ -z "$(cfg "$1_falhas")" ]; then
        alcance="$alcance e falta $1_falhas"
      else
        alcance="$alcance e $1_falhas não disse o quê"
      fi
      return
    fi
    git -c core.quotepath=off diff --name-only --no-renames "$(cat "$e/arvore")" "$arvore_obj" \
      | tr -d '\r' | grep -Ev '^docs/|\.md$' | sort -u > "$dir/delta-$1"
    m=$(motivo_inteira "$1" "$dir/delta-$1" "$(cat "$e/arvore")")
    if [ -n "$m" ]; then
      cmd_final=$inteiro
      alcance="inteira: $m"
      return
    fi
    if grep -qx INTEIRA "$e/cobertura"; then
      # Rodou inteiro na árvore anterior: do que o diff alcança, falta o que falhou e o que mudou.
      : > "$dir/alvos-$1"
    elif [ -n "$motivo" ]; then
      cmd_final=$inteiro
      alcance="inteira: $motivo"
      return
    else
      LC_ALL=C comm -23 "$dir/alvos-$1" "$e/cobertura" > "$dir/alvos-$1.resto"
      mv "$dir/alvos-$1.resto" "$dir/alvos-$1"
    fi
    {
      cat "$dir/alvos-$1" "$dir/falhas-$1"
      alvos_de "$1" "$dir/delta-$1" "$(cat "$e/arvore")"
    } | LC_ALL=C sort -u > "$dir/alvos-$1.todos"
    mv "$dir/alvos-$1.todos" "$dir/alvos-$1"
  elif [ -n "$motivo" ]; then
    cmd_final=$inteiro
    alcance="inteira: $motivo"
    return
  fi
  alvos=$(tr '\n' ' ' < "$dir/alvos-$1" | sed 's/ *$//')
  if [ -z "$alvos" ]; then
    alcance="nenhum alvo$sufixo"
    return
  fi
  cmd_final=${impacto%%\{alvos\}*}$alvos${impacto#*\{alvos\}}
  alcance="por impacto$sufixo: $alvos"
}

guardar_estado() { # <tipo> <1 se passou>
  e="$base/estado-$1"
  novo="$dir/estado-$1"
  if [ -z "$arvore_obj" ]; then
    rm -rf "$e"
    return
  fi
  mkdir -p "$novo"
  printf '%s\n' "$arvore_obj" > "$novo/arvore"
  case $alcance in
    inteira*) echo INTEIRA > "$novo/cobertura" ;;
    *)
      if [ "$usou_estado" = 1 ] && grep -qx INTEIRA "$e/cobertura"; then
        echo INTEIRA > "$novo/cobertura"
      else
        {
          [ "$usou_estado" = 1 ] && cat "$e/cobertura"
          cat "$dir/alvos-$1"
        } | LC_ALL=C sort -u > "$novo/cobertura"
      fi
      ;;
  esac
  : > "$novo/falhas"
  if [ "$2" != 1 ]; then
    case $alcance in
      inteira*) echo INTEIRA ;;
      *) cat "$dir/alvos-$1" ;;
    esac > "$novo/falhas"
    printf '%s\n' "$dir/$1.log" > "$novo/log"
    cp "$dir/$1.pulos-novos" "$novo/pulos"
    awk -F'\t' -v t="$1" '$1 == t { print ($2 == "pulou" ? "pulou teste" : "falhou") }' "$dir/etapas" > "$novo/resultado"
  fi
  rm -rf "$e"
  mv "$novo" "$e"
}

por_impacto() { # <tipo>
  tipo=$1
  resolver "$tipo"
  if [ -z "$cmd_final" ]; then
    case $alcance in
      n/a) resultado=n/a ;;
      *) resultado=nenhum_alvo ;;
    esac
    registrar "$tipo" "$resultado" 0 "$alcance" "" ""
    return
  fi
  if etapa "$tipo" "$cmd_final" "$alcance"; then
    passou=1
  else
    passou=0
  fi
  [ "$modo" = mudanca ] && [ -n "$(cfg "${tipo}_impacto")" ] && guardar_estado "$tipo" "$passou"
}

fechar() {
  case $geral in
    verde) codigo=0 ;;
    vermelho) codigo=1 ;;
    *) codigo=2 ;;
  esac
  awk -F'\t' -v id="$id" -v modo="$modo" -v geral="$geral" -v arvore="$arvore" -v dir="$dir" '
    function j(s,  r, p, c) {
      r = ""
      for (p = 1; p <= length(s); p++) {
        c = substr(s, p, 1)
        if (c == "\\" || c == "\"") r = r "\\"
        if (c != "\r" && c != "\t") r = r c
      }
      return "\"" r "\""
    }
    BEGIN {
      while ((getline l < (dir "/config")) > 0)
        if (index(l, "pulos_manuais\t") == 1) manuais = manuais (manuais == "" ? "" : ", ") j(substr(l, 15))
      printf "{\n  \"id\": %s,\n  \"modo\": %s,\n  \"status\": %s,\n  \"arvore\": %s,\n  \"pulos_manuais\": [%s],\n  \"etapas\": [", j(id), j(modo), j(geral), j(arvore), manuais
    }
    {
      arq = dir "/" $1 ".pulos"
      pulos = ""
      while ((getline l < arq) > 0) pulos = pulos (pulos == "" ? "" : ", ") j(l)
      close(arq)
      printf "%s\n    {\"nome\": %s, \"resultado\": %s, \"duracao_s\": %d, \"alcance\": %s, \"log\": %s, \"comando\": %s, \"pulos\": [%s]}", (NR > 1 ? "," : ""), j($1), j($2), $3, j($4), j($5), j($6), pulos
    }
    END { print "\n  ]\n}" }
  ' "$dir/etapas" > "$dir/resultado.json"
  cp "$dir/resultado.json" "$base/ultimo.json"
  {
    echo "spec-check $modo: $geral"
    awk -F'\t' '{ printf "  %-12s %-12s %5ss  %s\n", $1, $2, $3, $4 }' "$dir/etapas"
    awk -F'\t' '$2 == "falhou" || $2 == "pulou" { print $1 "\t" $2 "\t" $5 }' "$dir/etapas" \
      | while IFS="$(printf '\t')" read -r nome resultado log; do
        echo
        if [ "$resultado" = pulou ]; then
          echo "--- $nome pulou testes ($log):"
          head -n 40 "$dir/$nome.pulos-novos"
        else
          echo "--- $nome falhou, fim da saída ($log):"
          tail -n 40 "$log"
        fi
      done
    if [ -n "$(cfg pulos_manuais)" ]; then
      echo
      echo "Sem prova automática (exige uma pessoa): $(cfg pulos_manuais | tr '\n' ' ')"
    fi
    echo
    echo "Resultado: $base/ultimo.json"
  } > "$dir/resumo"
  printf '%s\n' "$codigo" > "$dir/fim.tmp"
  mv "$dir/fim.tmp" "$dir/fim"
}

executar() { # <id>
  id=$1
  dir="$base/execucoes/$id"
  modo=$(cat "$dir/modo")
  geral=verde
  usa_cache=1
  r=$(arvore_atual)
  arvore=${r%% *}
  arvore_obj=${r#* }
  [ "$arvore_obj" = "$r" ] && arvore_obj=
  [ -n "$arvore" ] || usa_cache=0
  [ "$modo" = versao ] && usa_cache=0
  : > "$dir/etapas"

  rodar_fixa() { # <nome>
    c=$(cfg "$1")
    if [ -n "$c" ]; then
      etapa "$1" "$c" inteira
    else
      registrar "$1" n/a 0 n/a "" ""
    fi
  }

  if [ "$modo" = passo ]; then
    n=0
    while IFS= read -r c; do
      n=$((n + 1))
      etapa "teste-$n" "$c" "do passo"
    done < "$dir/comandos"
    rodar_fixa build
    rodar_fixa lint
  else
    if [ "$modo" = mudanca ]; then
      if [ -n "$(cfg tela_testes)$(cfg integracao_testes)" ]; then
        lista_repo > "$dir/repo"
        {
          orfaos integracao "$dir/arquivos" | sed 's/^/integracao: nenhuma linha do mapa alcança /'
          orfaos tela "$dir/arquivos" | sed 's/^/tela: nenhuma linha do mapa alcança /'
        } > "$dir/mapa.log"
        if [ -s "$dir/mapa.log" ]; then
          geral=vermelho
          registrar mapa falhou 0 "teste do diff fora do mapa" "$dir/mapa.log" ""
        else
          registrar mapa ok 0 "testes do diff no mapa" "" ""
        fi
      else
        registrar mapa n/a 0 "sem *_testes" "" ""
      fi
    fi
    rodar_fixa lint
    rodar_fixa build
    rodar_fixa suite
    if [ "$geral" = verde ]; then
      por_impacto integracao
      por_impacto tela
    else
      registrar integracao nao_rodou 0 "o básico não ficou verde" "" ""
      registrar tela nao_rodou 0 "o básico não ficou verde" "" ""
    fi
  fi
  fechar
}

vivo() {
  [ -f "$1/pid" ] && kill -0 "$(cat "$1/pid")" 2>/dev/null
}

aguardar() { # <id>
  alvo="$base/execucoes/$1"
  t=0
  while [ ! -f "$alvo/fim" ]; do
    if [ "$ESPERA" -gt 0 ] && [ "$t" -ge "$ESPERA" ]; then
      echo "spec-check: ainda rodando ($1). Sem laço de acompanhamento: rode 'sh $self esperar'."
      exit 3
    fi
    if ! vivo "$alvo"; then
      sleep 1
      [ -f "$alvo/fim" ] && break
      echo "spec-check: a execução $1 morreu antes de terminar. Veja $alvo" >&2
      exit 1
    fi
    sleep 2
    t=$((t + 2))
  done
  cat "$alvo/resumo"
  exit "$(cat "$alvo/fim")"
}

comando=${1:-}
[ $# -gt 0 ] && shift

case $comando in
  _worker)
    executar "$1"
    exit 0
    ;;
  esperar)
    [ -f "$base/atual" ] || {
      echo "spec-check: nenhuma execução para esperar" >&2
      exit 4
    }
    aguardar "$(cat "$base/atual")"
    ;;
  passo)
    [ $# -ge 1 ] || uso
    ;;
  mudanca | versao | auditar)
    [ $# -eq 0 ] || uso
    ;;
  *)
    uso
    ;;
esac

if [ "$comando" = auditar ]; then
  dir=$(mktemp -d)
  trap 'rm -rf "$dir"' EXIT
  [ -f "$CONFIG" ] || {
    echo "spec-check: falta $CONFIG. Gere-o como manda a skill spec-check." >&2
    exit 4
  }
  ler_config > "$dir/config"
  validar_config
  auditar
  exit $?
fi

if [ -f "$base/atual" ]; then
  anterior=$(cat "$base/atual")
  if [ ! -f "$base/execucoes/$anterior/fim" ] && vivo "$base/execucoes/$anterior"; then
    echo "spec-check: já existe uma execução em andamento ($anterior). Rode 'sh $self esperar'."
    exit 3
  fi
fi

id=$(date +%Y%m%d-%H%M%S)-$$
dir="$base/execucoes/$id"
mkdir -p "$dir"
printf '%s\n' "$comando" > "$dir/modo"

if [ -f "$CONFIG" ]; then
  ler_config > "$dir/config"
  validar_config
elif [ "$comando" = passo ]; then
  : > "$dir/config"
else
  echo "spec-check: falta $CONFIG. Gere-o como manda a skill spec-check." >&2
  rm -rf "$dir"
  exit 4
fi

: > "$dir/comandos"
if [ "$comando" = passo ]; then
  for c in "$@"; do
    printf '%s\n' "$c" >> "$dir/comandos"
  done
fi

{
  git -c core.quotepath=off diff --name-only --no-renames HEAD 2>/dev/null
  git -c core.quotepath=off ls-files -o --exclude-standard
} | tr -d '\r' | grep -Ev '^docs/|\.md$' | sort -u > "$dir/arquivos"

printf '%s\n' "$id" > "$base/atual"
nohup sh "$self" _worker "$id" > "$dir/worker.log" 2>&1 < /dev/null &
echo $! > "$dir/pid"
aguardar "$id"
