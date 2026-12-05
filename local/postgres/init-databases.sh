#!/bin/sh
# Executado pela imagem oficial do Postgres apenas na primeira inicialização (volume vazio).
# Cria um banco e um usuário por serviço e aplica o init.sql de cada um.
set -eu

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" <<SQL
CREATE USER ngo_user WITH PASSWORD '${NGO_DB_PASSWORD}';
CREATE DATABASE ngo_db OWNER ngo_user;
CREATE USER donation_user WITH PASSWORD '${DONATION_DB_PASSWORD}';
CREATE DATABASE donation_db OWNER donation_user;
SQL

psql -v ON_ERROR_STOP=1 --username ngo_user --dbname ngo_db -f /sql/ngo/init.sql
psql -v ON_ERROR_STOP=1 --username donation_user --dbname donation_db -f /sql/donation/init.sql
