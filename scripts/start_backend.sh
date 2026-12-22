#!/usr/bin/env bash
# Start the NOVA backend for local development (port 8787 by default).
# Creates backend/.env from .env.example on first run with a random JWT secret.
set -e
cd "$(dirname "$0")/../backend"
[ -d node_modules ] || npm install
if [ ! -f .env ]; then
  cp ../.env.example .env
  secret=$(node -e "console.log(require('crypto').randomBytes(48).toString('hex'))")
  if grep -q '^NOVA_JWT_SECRET=' .env; then
    sed -i "s|^NOVA_JWT_SECRET=.*|NOVA_JWT_SECRET=$secret|" .env
  else
    echo "NOVA_JWT_SECRET=$secret" >> .env
  fi
  echo "Created backend/.env with a random JWT secret."
fi
exec npm start
