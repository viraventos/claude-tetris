#!/usr/bin/env bash
# Triaxe automática de issues con Claude.
#
#   issue-triage.sh prepare  -> escribe .triage/issue.md e .triage/available-labels.json
#   issue-triage.sh apply    -> aplica .triage/labels.txt e inserta .triage/diagnosis.md no corpo da issue
#
# Require: GH_TOKEN, ISSUE_NUMBER, GITHUB_REPOSITORY (ou REPO).
set -euo pipefail

REPO="${REPO:-${GITHUB_REPOSITORY:?falta GITHUB_REPOSITORY}}"
ISSUE="${ISSUE_NUMBER:?falta ISSUE_NUMBER}"
DIR=".triage"
START='<!-- claude-triage:start -->'
END='<!-- claude-triage:end -->'

# Elimina do texto de stdin a sección de diagnóstico previa (entre marcadores).
strip_triage() {
  perl -0pe 's/\s*<!-- claude-triage:start -->.*?<!-- claude-triage:end -->\s*/\n/sg; s/\s+\z/\n/'
}

prepare() {
  mkdir -p "$DIR"
  local title body
  title="$(gh issue view "$ISSUE" --repo "$REPO" --json title --jq .title)"
  body="$(gh issue view "$ISSUE" --repo "$REPO" --json body --jq .body | strip_triage)"
  {
    printf '# %s\n\n' "$title"
    printf '%s\n' "$body"
  } > "$DIR/issue.md"
  gh label list --repo "$REPO" --limit 200 --json name,description > "$DIR/available-labels.json"
  rm -f "$DIR/labels.txt" "$DIR/diagnosis.md"
  echo "Preparado $DIR/issue.md ($(wc -c < "$DIR/issue.md") bytes)"
}

apply() {
  [[ -s "$DIR/diagnosis.md" ]] || { echo "::error::Claude non xerou $DIR/diagnosis.md"; exit 1; }
  [[ -f "$DIR/labels.txt" ]] || { echo "::error::Claude non xerou $DIR/labels.txt"; exit 1; }

  # Labels: só as que existen no repo.
  local available label
  local -a to_add=()
  available="$(gh label list --repo "$REPO" --limit 200 --json name --jq '.[].name')"
  while IFS= read -r label || [[ -n "$label" ]]; do
    label="$(printf '%s' "$label" | sed 's/^[[:space:]-]*//; s/[[:space:]]*$//')"
    [[ -z "$label" ]] && continue
    if grep -Fxq -- "$label" <<< "$available"; then
      to_add+=("$label")
    else
      echo "::warning::Ignorando label inexistente: $label"
    fi
  done < "$DIR/labels.txt"

  if ((${#to_add[@]})); then
    local joined
    joined="$(IFS=,; echo "${to_add[*]}")"
    gh issue edit "$ISSUE" --repo "$REPO" --add-label "$joined"
    echo "Labels engadidas: $joined"
  fi

  # Corpo: texto do autor (sen diagnóstico vello) + diagnóstico novo entre marcadores.
  local current
  current="$(gh issue view "$ISSUE" --repo "$REPO" --json body --jq .body | strip_triage)"
  {
    printf '%s\n\n' "$current"
    printf '%s\n' "$START"
    printf -- '---\n\n'
    printf '## 🤖 Diagnóstico automático (Claude) — %s\n\n' "$(date -u +%Y-%m-%d)"
    # Evita que o diagnóstico conteña marcadores que rompan a seguinte execución.
    sed -e "s/<!-- claude-triage:\(start\|end\) -->//g" "$DIR/diagnosis.md"
    printf '\n%s\n' "$END"
  } > "$DIR/new-body.md"

  gh issue edit "$ISSUE" --repo "$REPO" --body-file "$DIR/new-body.md"
  echo "Diagnóstico actualizado na issue #$ISSUE"
}

case "${1:-}" in
  prepare) prepare ;;
  apply) apply ;;
  *) echo "Uso: $0 prepare|apply" >&2; exit 2 ;;
esac
