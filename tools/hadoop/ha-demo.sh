#!/usr/bin/env bash
# Демо отказоустойчивости HDFS: гасим один DataNode и убеждаемся, что файл
# по-прежнему доступен (репликация 2), а потом возвращаем узел.
set -euo pipefail

HADOOP_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$HADOOP_DIR"
NN=hadoop-namenode
SRC=/demo/input/words.txt

if ! docker exec "$NN" hdfs dfs -test -e "$SRC"; then
  echo "В HDFS нет $SRC — сначала выполни: bash tools/hadoop/demo.sh"
  exit 1
fi

echo "=== 1. До отказа ==="
docker exec "$NN" hdfs dfsadmin -report -live | grep -E '^(Live datanodes|Hostname:)' || true
docker exec "$NN" hdfs fsck "$SRC" | grep -E 'Status:|Total blocks|Average block replication' || true

echo "=== 2. Останавливаю hadoop-datanode1 ==="
docker stop hadoop-datanode1

echo -n "Жду, когда NameNode останется с одним живым DataNode"
live=0
for _ in $(seq 1 40); do
  n=$(docker exec "$NN" hdfs dfsadmin -report -live 2>/dev/null \
        | sed -n 's/^Live datanodes (\([0-9][0-9]*\)).*/\1/p' || true)
  if [ "${n:-0}" = "1" ]; then live=1; break; fi
  echo -n "."; sleep 3
done
echo
if [ "$live" -ne 1 ]; then
  echo "ERROR: NameNode всё ещё видит больше одного DataNode. Остановлено."
  docker start hadoop-datanode1 || true
  exit 1
fi
docker exec "$NN" hdfs dfsadmin -report -live | grep -E '^(Live datanodes|Hostname:)' || true

echo "=== 3. Файл всё ещё читается (данные взялись с оставшегося DataNode) ==="
docker exec "$NN" hdfs dfs -cat "$SRC" | sed -n '1,3p'
# Считаем строки потоком: файл пишется в stdout контейнера и идёт по трубе на хост
# (docker exec не монтирует host /tmp внутрь контейнера — поэтому не -get в /tmp).
lines=$(docker exec "$NN" hdfs dfs -cat "$SRC" | wc -l)
echo "  прочитано строк: $lines"
if [ "$lines" = "30000" ]; then echo "  файл прочитан целиком: 30 000 строк"; fi

echo "=== 4. fsck при одном живом DataNode: видим under-replicated блоки ==="
docker exec "$NN" hdfs fsck "$SRC" -files -blocks | grep -E 'Status:|Total blocks|Average block replication|Under-replicated|Missing blocks|Number of data-nodes' || true

echo "=== 5. Возвращаю hadoop-datanode1 ==="
docker start hadoop-datanode1
echo -n "Жду, когда DataNode вернётся в строй"
back=0
for _ in $(seq 1 40); do
  n=$(docker exec "$NN" hdfs dfsadmin -report -live 2>/dev/null \
        | sed -n 's/^Live datanodes (\([0-9][0-9]*\)).*/\1/p' || true)
  if [ "${n:-0}" = "2" ]; then back=1; break; fi
  echo -n "."; sleep 3
done
echo
if [ "$back" -ne 1 ]; then
  echo "ERROR: DataNode не вернулся за 120 с. Логи:"
  docker logs --tail 20 hadoop-datanode1 2>&1 || true
  exit 1
fi
echo "=== 6. После возврата: жду, пока репликация восстановится ==="
rep_ok=0
for _ in $(seq 1 40); do
  # В выводе fsck между ':' и числом несколько пробелов — поэтому regex, а не literal.
  if docker exec "$NN" hdfs fsck "$SRC" 2>/dev/null | grep -Eq 'Average block replication:[[:space:]]+2\.0'; then rep_ok=1; break; fi
  echo -n "."; sleep 3
done
echo
if [ "$rep_ok" -ne 1 ]; then
  echo "ВНИМАНИЕ: репликация ещё не 2.0 (NameNode добьёт недореплицированные блоки в фоне)."
fi
docker exec "$NN" hdfs fsck "$SRC" -files -blocks | grep -E 'Status:|Total blocks|Average block replication|Under-replicated|Number of data-nodes' || true
