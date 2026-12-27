#!/usr/bin/env bash
# Запуск учебной Hadoop-лаборатории AccessDesk (HDFS + YARN) в Docker Compose.
# Лаборатория отдельная: не входит в k3s и не используется приложением AccessDesk.
set -euo pipefail

HADOOP_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$HADOOP_DIR"
COMPOSE=(docker compose -f "$HADOOP_DIR/docker-compose.yaml")
NN=hadoop-namenode
RM=hadoop-resourcemanager
IMAGE=apache/hadoop:3.4.3

echo "=== Hadoop 3.4.3: запуск HDFS + YARN (Docker Compose) ==="
command -v docker >/dev/null 2>&1 || { echo "ERROR: docker не найден"; exit 1; }

# Лаборатории нужно ~2.5-3 ГБ свободной памяти (5 JVM). Если её мало —
# подсказываем, что можно временно остановить (Jenkins/Nexus/Zabbix или Wazuh).
mem_avail_mb=$(( $(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null || echo 0) / 1024 ))
echo "Свободно памяти в WSL: ${mem_avail_mb} МБ"
if [ "$mem_avail_mb" -lt 2500 ]; then
  echo "ВНИМАНИЕ: меньше 2.5 ГБ свободно — контейнеры могут быть убиты OOM."
  echo "  Временно освободить:  docker stop jenkins nexus"
  echo "  (Zabbix/Wazuh важнее не трогать; после демо: docker start jenkins nexus)"
fi

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "Образ $IMAGE не найден — скачиваю (~1.2 ГБ, один раз)..."
  docker pull "$IMAGE"
fi

# bind-mount каталоги: владелец — текущий пользователь WSL (uid 1000),
# внутри контейнера это hadoop (uid 1000), поэтому запись разрешена.
mkdir -p data/namenode data/datanode1 data/datanode2 sample
chmod u+rwx data data/namenode data/datanode1 data/datanode2 sample

echo "Поднимаю контейнеры..."
"${COMPOSE[@]}" up -d

echo -n "Жду NameNode и два живых DataNode"
nn_ready=0
for _ in $(seq 1 45); do
  n=$(docker exec "$NN" hdfs dfsadmin -report -live 2>/dev/null \
        | sed -n 's/^Live datanodes (\([0-9][0-9]*\)).*/\1/p' || true)
  if [ -n "${n:-}" ] && [ "$n" -ge 2 ]; then nn_ready=1; break; fi
  echo -n "."; sleep 2
done
echo
if [ "$nn_ready" -ne 1 ]; then
  echo "ERROR: NameNode/DataNode не поднялись за 90 с. Диагностика:"
  "${COMPOSE[@]}" ps || true
  for c in "$NN" hadoop-datanode1 hadoop-datanode2; do
    echo "--- $c (последние строки) ---"
    docker logs --tail 20 "$c" 2>&1 || true
  done
  exit 1
fi
echo "HDFS готов: NameNode + 2 DataNode."

echo -n "Жду NodeManager в YARN"
rm_ready=0
for _ in $(seq 1 30); do
  if docker exec "$RM" yarn node -list -states RUNNING 2>/dev/null | grep -q 'RUNNING'; then rm_ready=1; break; fi
  echo -n "."; sleep 2
done
echo
if [ "$rm_ready" -ne 1 ]; then
  echo "ERROR: NodeManager не зарегистрировался за 60 с. Логи:"
  docker logs --tail 30 hadoop-nodemanager 2>&1 || true
  docker logs --tail 20 "$RM" 2>&1 || true
  exit 1
fi
echo "YARN готов: ResourceManager + 1 NodeManager."

cat <<'EOF'
============================================================
Hadoop запущен (только 127.0.0.1):
  NameNode UI         http://localhost:9870
  ResourceManager UI  http://localhost:8088
Дальше:
  bash tools/hadoop/demo.sh       # HDFS + WordCount на YARN
  bash tools/hadoop/ha-demo.sh    # отказ одного DataNode
  bash tools/hadoop/down.sh       # остановить (данные сохранятся)
Если WSL не хватает памяти: временно остановите Jenkins/Nexus
(docker stop jenkins nexus), после демо верните (docker start ...).
============================================================
EOF
