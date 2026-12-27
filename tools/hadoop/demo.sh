#!/usr/bin/env bash
# Демо Hadoop: HDFS (блоки, реплики) + WordCount на YARN (MapReduce).
set -euo pipefail

HADOOP_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$HADOOP_DIR"
NN=hadoop-namenode
RM=hadoop-resourcemanager
JAR=/opt/hadoop/share/hadoop/mapreduce/hadoop-mapreduce-examples-3.4.3.jar
SAMPLE="$HADOOP_DIR/sample/words.txt"
SRC=/demo/input/words.txt
LOG="${TMPDIR:-/tmp}/accessdesk-hadoop-wordcount.log"

if ! docker exec "$NN" hdfs dfsadmin -report -live >/dev/null 2>&1; then
  echo "Кластер Hadoop не запущен. Сначала: bash tools/hadoop/up.sh"
  exit 1
fi

echo "=== 1. Кластер HDFS ==="
docker exec "$NN" hdfs dfsadmin -report -live | grep -E '^(Live datanodes|Name:|Hostname:)' || true

echo "=== 2. Готовлю входной файл (30 000 строк, ~2.3 МБ) ==="
mkdir -p sample
if [ ! -s "$SAMPLE" ]; then
  awk 'BEGIN{
    for(i=1;i<=30000;i++){
      printf "access desk request approve reject audit\n";
      if(i%2==0) printf "access desk request approve\n";
      if(i%3==0) printf "linux terraform kubernetes wazuh zabbix hadoop hdfs yarn\n";
      if(i%7==0) printf "access desk audit\n";
    }
  }' > "$SAMPLE"
fi
ls -lh "$SAMPLE" | awk '{print "  вход: " $9 ", " $5}'

echo "=== 3. Заливаю в HDFS $SRC ==="
docker exec "$NN" hdfs dfs -mkdir -p /demo/input
docker exec "$NN" hdfs dfs -rm -r -f -skipTrash "$SRC" >/dev/null 2>&1 || true
docker exec "$NN" hdfs dfs -put /samples/words.txt "$SRC"
docker exec "$NN" hdfs dfs -ls -h /demo/input

echo "=== 4. Блоки и их реплики (fsck) ==="
docker exec "$NN" hdfs fsck "$SRC" -files -blocks -locations

echo "=== 5. WordCount через YARN (MapReduce) ==="
docker exec "$NN" hdfs dfs -rm -r -f -skipTrash /demo/output >/dev/null 2>&1 || true
echo "  полный лог задачи: $LOG"
if ! docker exec "$RM" yarn jar "$JAR" wordcount "$SRC" /demo/output/wc >"$LOG" 2>&1; then
  echo "ERROR: WordCount завершился с ошибкой. Последние строки $LOG:"
  tail -30 "$LOG" || true
  exit 1
fi
tail -6 "$LOG" || true
docker exec "$NN" hdfs dfs -test -e /demo/output/wc/_SUCCESS
echo "WordCount: SUCCESS"

echo "=== 6. Результат (топ-15 слов по числу вхождений) ==="
docker exec "$NN" bash -c 'hdfs dfs -cat /demo/output/wc/part-r-00000 | sort -k2,2nr | head -15'

echo "=== 7. Убеждаемся, что задача реально прошла в YARN ==="
docker exec "$RM" yarn application -list -appStates FINISHED 2>/dev/null | grep -E 'application_|Total number' || true
echo "(EOF)"

echo "=== 8. Данные лежат на обоих DataNode ==="
for dn in hadoop-datanode1 hadoop-datanode2; do
  size=$(docker exec "$dn" du -sh /data/data 2>/dev/null | awk '{print $1}')
  echo "  $dn: $size"
done

echo "=== 9. fsck исходного файла (сводка) ==="
docker exec "$NN" hdfs fsck "$SRC" -files -blocks | grep -E 'Status:|Total blocks|Average block replication|Default replication factor|Number of data-nodes' || true
echo "=== 10. Сводка по памяти контейнеров ==="
docker stats --no-stream --format '  {{.Name}}  MEM={{.MemUsage}}' hadoop-namenode hadoop-datanode1 hadoop-datanode2 hadoop-resourcemanager hadoop-nodemanager || true
