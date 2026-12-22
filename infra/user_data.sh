#!/bin/bash
# Primeira inicialização da EC2 (Amazon Linux 2023, ARM). Template do Terraform:
# os valores entre $${...} com nome em minúsculas vêm do main.tf.
set -euxo pipefail

dnf install -y docker
systemctl enable --now docker

# Plugin do Docker Compose (não vem no repositório do Amazon Linux).
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL "https://github.com/docker/compose/releases/download/v5.8.1/docker-compose-linux-$(uname -m)" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

mkdir -p /opt/refila

# Script de deploy, chamado aqui no primeiro boot e pelo GitHub Actions via SSM a cada push na main.
# Uso: /opt/refila/deploy.sh [sha-do-commit]   (sem argumento = main / imagem latest)
cat > /opt/refila/deploy.sh <<'SCRIPT'
#!/bin/bash
set -euo pipefail
VERSAO="$${1:-main}"
TAG=latest
[ "$VERSAO" != main ] && TAG="$VERSAO"
cd /opt/refila

curl -fsSL "https://raw.githubusercontent.com/${repositorio}/$VERSAO/deploy/docker-compose.prod.yml" \
  -o docker-compose.yml

SENHA=$(aws ssm get-parameter --region ${regiao} --name ${parametro_senha} \
  --with-decryption --query Parameter.Value --output text)
umask 077
cat > .env <<EOF
POSTGRES_PASSWORD=$SENHA
AWS_REGION=${regiao}
IMAGEM=${imagem}:$TAG
EOF

docker compose pull
docker compose up -d --wait --remove-orphans
docker image prune -f
echo "deploy ok: ${imagem}:$TAG"
SCRIPT
chmod 700 /opt/refila/deploy.sh

# Se a imagem ainda não existir no GHCR, o primeiro deploy pelo GitHub Actions sobe a aplicação.
/opt/refila/deploy.sh || echo "primeiro deploy falhou; rode o workflow de deploy"
