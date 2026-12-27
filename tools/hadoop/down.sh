#!/usr/bin/env bash
# Остановить Hadoop-лабораторию. Данные в tools/hadoop/data/ сохраняются:
# следующий up.sh поднимет кластер с тем же кластерID и файлами.
set -euo pipefail

HADOOP_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$HADOOP_DIR"
docker compose -f "$HADOOP_DIR/docker-compose.yaml" stop
echo "Hadoop остановлен. Данные остались в $HADOOP_DIR/data/"
echo "Удалить данные полностью (ОСТОРОЖНО): rm -rf tools/hadoop/data"
