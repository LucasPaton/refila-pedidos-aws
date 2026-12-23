# Versao PowerShell de teste_ponta_a_ponta.sh (nao precisa de jq).
# Precisa do compose no ar: docker compose up -d --build --wait
$ErrorActionPreference = 'Stop'
$API = if ($env:API) { $env:API } else { 'http://localhost:8000' }

function New-Pedido([hashtable]$Pedido) {
  $corpo = [Text.Encoding]::UTF8.GetBytes(($Pedido | ConvertTo-Json -Compress))
  (Invoke-RestMethod -Method Post "$API/pedidos" -Body $corpo -ContentType 'application/json; charset=utf-8').id
}
function Wait-Status($Id, [string]$Esperado) {  # espera ate 60s
  for ($i = 0; $i -lt 60; $i++) {
    $atual = (Invoke-RestMethod "$API/pedidos/$Id").status
    if ($atual -eq $Esperado) { return }
    Start-Sleep 1
  }
  throw "pedido $Id deveria estar '$Esperado' mas esta '$atual'"
}

$dlqAntes = (Invoke-RestMethod "$API/dlq").mensagens

Write-Host "1) pedidos normais devem ficar 'processado'"
$ids = foreach ($cliente in 'ana', 'bruno', 'carla') {
  New-Pedido @{ cliente = $cliente; descricao = 'teste'; valor = '25.90' }
}
foreach ($id in $ids) { Wait-Status $id 'processado'; Write-Host "   pedido $id processado" }

Write-Host "2) listagem por status"
$processados = @(Invoke-RestMethod "$API/pedidos?status=processado" | ForEach-Object { $_ })
if (-not ($processados | Where-Object { $_.id -eq $ids[0] })) {
  throw "pedido $($ids[0]) nao aparece em /pedidos?status=processado"
}

Write-Host "3) falha forcada deve virar 'falhou' e ir para a DLQ"
$idFalha = New-Pedido @{ cliente = 'dario'; descricao = 'vai falhar'; valor = '10.00'; simular_falha = $true }
Wait-Status $idFalha 'falhou'
$tentativas = (Invoke-RestMethod "$API/pedidos/$idFalha").tentativas
if ($tentativas -ne 3) { throw "esperava 3 tentativas, houve $tentativas" }
$dlqDepois = (Invoke-RestMethod "$API/dlq").mensagens
if ($dlqDepois -ne $dlqAntes + 1) { throw "DLQ tinha $dlqAntes e agora tem $dlqDepois" }
Write-Host "   pedido $idFalha falhou apos $tentativas tentativas e esta na DLQ"

Write-Host "4) entrada invalida e recusada"
$codigo = 200
try {
  Invoke-RestMethod -Method Post "$API/pedidos" -Body '{"cliente":"","descricao":"x","valor":-1}' -ContentType 'application/json' | Out-Null
} catch {
  $codigo = [int]$_.Exception.Response.StatusCode
}
if ($codigo -ne 422) { throw "esperava 422, veio $codigo" }

Write-Host "OK: teste de ponta a ponta passou"
