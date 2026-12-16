#!/usr/bin/env bash
# Teste de ponta a ponta: precisa do compose no ar (docker compose up -d --build --wait).
set -euo pipefail

API="${API:-http://localhost:8000}"

falhar() { echo "FALHOU: $*" >&2; exit 1; }

criar() {  # $1 = JSON do pedido; imprime o id
  curl -fsS -X POST "$API/pedidos" -H 'Content-Type: application/json' -d "$1" | jq -r .id
}

esperar_status() {  # $1 = id, $2 = status esperado; espera até 60s
  for _ in $(seq 1 60); do
    atual=$(curl -fsS "$API/pedidos/$1" | jq -r .status)
    [ "$atual" = "$2" ] && return 0
    sleep 1
  done
  falhar "pedido $1 deveria estar '$2' mas está '$atual'"
}

dlq_antes=$(curl -fsS "$API/dlq" | jq .mensagens)

echo "1) pedidos normais devem ficar 'processado'"
ids=()
for cliente in ana bruno carla; do
  ids+=("$(criar "{\"cliente\":\"$cliente\",\"descricao\":\"teste\",\"valor\":\"25.90\"}")")
done
for id in "${ids[@]}"; do
  esperar_status "$id" processado
  echo "   pedido $id processado"
done

echo "2) listagem por status"
curl -fsS "$API/pedidos?status=processado" | jq -e --argjson id "${ids[0]}" 'any(.[]; .id == $id)' > /dev/null \
  || falhar "pedido ${ids[0]} não aparece em /pedidos?status=processado"

echo "3) falha forçada deve virar 'falhou' e ir para a DLQ"
id_falha=$(criar '{"cliente":"dario","descricao":"vai falhar","valor":"10.00","simular_falha":true}')
esperar_status "$id_falha" falhou
tentativas=$(curl -fsS "$API/pedidos/$id_falha" | jq .tentativas)
[ "$tentativas" -eq 3 ] || falhar "esperava 3 tentativas, houve $tentativas"
dlq_depois=$(curl -fsS "$API/dlq" | jq .mensagens)
[ "$dlq_depois" -eq $((dlq_antes + 1)) ] || falhar "DLQ tinha $dlq_antes e agora tem $dlq_depois"
echo "   pedido $id_falha falhou após $tentativas tentativas e está na DLQ"

echo "4) entrada inválida é recusada"
codigo=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$API/pedidos" \
  -H 'Content-Type: application/json' -d '{"cliente":"","descricao":"x","valor":-1}')
[ "$codigo" = "422" ] || falhar "esperava 422, veio $codigo"

echo "OK: teste de ponta a ponta passou"
