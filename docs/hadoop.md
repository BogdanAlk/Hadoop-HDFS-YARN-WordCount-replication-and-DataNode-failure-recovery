# Hadoop (HDFS + YARN + MapReduce) — учебная лаборатория

> **Статус:** файлы добавлены (`tools/hadoop/`, `docs/hadoop.md`,
> `docs/demos/hadoop.md`), на стенде ещё не запускались. Ниже — как устроено,
> как запустить и что должно получиться. После прогона сюда вписываются
> фактические выводы.

## Зачем это здесь

AccessDesk — портал заявок на ИТ-доступ. Hadoop к самому порталу **не
относится** и в кластер k3s не входит: это отдельная учебная лаборатория,
чтобы на практике увидеть, как работают распределённая файловая система
(HDFS) и распределённые вычисления (YARN + MapReduce). Она живёт в Docker
Compose на хосте WSL, рядом с Jenkins/Nexus/Zabbix, и не влияет на работающий
стенд AccessDesk.

## Архитектура

```
 Docker Compose на хосте WSL (сеть accessdesk-hadoop_default)
 ┌──────────────────────────────────────────────────────────────────────┐
 │  namenode            hdfs://namenode:8020   UI :9870                 │
 │   └─ метаданные в tools/hadoop/data/namenode                        │
 │  datanode1  ──────┐  блоки в tools/hadoop/data/datanode1             │
 │  datanode2  ──────┘  блоки в tools/hadoop/data/datanode2  (реплика 2)│
 │  resourcemanager    :8088 (UI), :8032 — планировщик YARN            │
 │  nodemanager        1 узел, 1536 МБ / 2 vCore — запускает задачи    │
 └──────────────────────────────────────────────────────────────────────┘
```

- **NameNode** — метаданные (какие файлы, на какие блоки разбиты, где лежат
  блоки). **DataNode** — сами блоки; при `dfs.replication=2` каждый блок
  лежит на обоих DataNode.
- **ResourceManager** распределяет задачи по NodeManager'ам; **WordCount**
  (MapReduce) идёт как приложение YARN: ApplicationMaster → map → reduce,
  результат в HDFS.
- UI только на `127.0.0.1`: NameNode http://localhost:9870, ResourceManager
  http://localhost:8088 — из браузера Windows через проброс портов WSL.
- Данные — в `tools/hadoop/data/` (bind-mount): переживают `down.sh` и
  перезапуск контейнеров. Удалить: `rm -rf tools/hadoop/data` (формат
  NameNode выполнится заново при следующем `up.sh`).

## Конфигурация (почему так)

Образ `apache/hadoop:3.4.3`: официальный, удобно — при старте сам генерирует
`/etc/hadoop/*.xml` из переменных `<ФАЙЛ>-SITE.XML_<свойство>=<значение>`
(скрипт envtoconf.py), поэтому вся настройка — в одном `tools/hadoop/hadoop.env`.

| Что | Значение | Зачем |
|---|---|---|
| `dfs.replication` | 2 | два DataNode — каждый блок хранится дважды, отказ одного не теряет данные |
| `dfs.blocksize` | 1 МиБ | файл ~2.3 МБ = 3 блока — видно разбиение (в проде 128 МиБ) |
| `dfs.heartbeat.interval` / `recheck-interval` | 3 с / 10 с | «мёртвый» DataNode определяется через ~50 с, а не 10 минут |
| `dfs.namenode.name.dir` + `ENSURE_NAMENODE_DIR` | `/data/name` | bind-mount; формат только если каталога ещё нет (повторный старт не форматирует, clusterID сохраняется) |
| `dfs.datanode.data.dir` | `/data/data` | блоки на диске каждого DataNode |
| `yarn.nodemanager.resource.*` | 1536 МБ, 2 vCore | маленький YARN; контейнеры AM/map/reduce по 512 МБ (`-Xmx384m`) |
| `maximum-am-resource-percent` | 0.5 | чтобы AM (512 МБ) влезал в долю 1536×0.5=768 МБ (иначе задача висит в ACCEPTED) |
| `yarn.application.classpath` | `/etc/hadoop,...` абсолютные пути | без подстановки `$HADOOP_HOME` в env-файле |
| `HADOOP_HEAPSIZE_MAX` | NN 384m, DN 256m, RM 320m, NM 384m | 5 JVM укладываются в память ноутбука |

## Запуск

```bash
cd ~/accessdesk
SRC=/mnt/c/Users/bogda/Documents/deepseek-harness/default-workspace/accessdesk
cp -r "$SRC/tools/hadoop" tools/hadoop
cp "$SRC/docs/hadoop.md" docs/hadoop.md
cp "$SRC/docs/demos/hadoop.md" docs/demos/hadoop.md
sed -i 's/\r$//' tools/hadoop/*.sh tools/hadoop/hadoop.env
chmod +x tools/hadoop/*.sh

bash tools/hadoop/up.sh
```

- Образ `apache/hadoop:3.4.3` (~1.2 ГБ) скачается при первом запуске.
- **Память.** Пять контейнеров — ~2.5–3 ГБ. Если WSL близко к пределу, скрипт
  предупредит; временно `docker stop jenkins nexus`, после демо
  `docker start jenkins nexus` (Zabbix и Wazuh лучше не трогать).
- `up.sh` создаёт `data/*`, поднимает compose, ждёт `Live datanodes (2)` и
  NodeManager `RUNNING`. При неудаче печатает последние логи контейнеров.

Ожидаемый финал `up.sh`:

```
HDFS готов: NameNode + 2 DataNode.
YARN готов: ResourceManager + 1 NodeManager.
Hadoop запущен (только 127.0.0.1):
  NameNode UI         http://localhost:9870
  ResourceManager UI  http://localhost:8088
```

## Демо 1 — HDFS и WordCount

```bash
bash tools/hadoop/demo.sh
```

Скрипт: печатает живые DataNode'ы → генерирует `sample/words.txt` (~30 000
строк, ~2.3 МБ) → кладёт в HDFS `/demo/input/words.txt` → `hdfs fsck -files
-blocks -locations` (3 блока по 1 МиБ, каждый на двух DataNode) → запускает
`yarn jar hadoop-mapreduce-examples-3.4.3.jar wordcount` → проверяет `_SUCCESS`
→ показывает топ-15 слов → `yarn application -list -appStates FINISHED` →
размер данных на дисках обоих DataNode → `docker stats`.

Ожидаемые ключевые строки:

```
Status: HEALTHY
Total blocks: 3
Average block replication: 2.0
Live datanodes (2):
  Hostname: datanode1
  Hostname: datanode2
...
WordCount: SUCCESS
...
application_...  FINISHED
```

Точные числа вписываются в `docs/demos/hadoop.md` после прогона.

## Демо 2 — отказ DataNode

```bash
bash tools/hadoop/ha-demo.sh
```

Останавливает `hadoop-datanode1`, ждёт, пока NameNode останется с одним живым
DataNode (~50 с — heartbeat), читает файл (`hdfs dfs -cat`, `-get`), показывает
`fsck` (файл цел, блоки under-replicated), возвращает DataNode и ждёт
`Live datanodes (2)` и `Average block replication: 2.0`.

Ожидаемо:

```
Live datanodes (1):
  Hostname: datanode2
...
Average block replication: 1.0
Under-replicated blocks: 3
...
Live datanodes (2):
...
Average block replication: 2.0
```

## Остановка и сброс

```bash
bash tools/hadoop/down.sh        # docker compose stop, данные в data/ остаются
# полный сброс:
bash tools/hadoop/down.sh && rm -rf tools/hadoop/data
```

`docker compose down` без `-v` тоже безопасен (bind-mount в `data/`).

## Если не работает

| Симптом | Что проверить |
|---|---|
| `up.sh`: контейнеры Exited | `docker logs hadoop-namenode` / `hadoop-datanode1`: права на `data/` (владелец uid 1000) или память |
| `Live datanodes (0)` | несовпадение clusterID (NameNode переформатировался, если `data/namenode` удалили, а `data/datanode*` нет) → `bash down.sh && rm -rf tools/hadoop/data && bash up.sh` |
| WordCount долго `ACCEPTED` | `docker exec hadoop-resourcemanager yarn node -list` (RUNNING?); память YARN и AM-порог 0.5 |
| WordCount `FAILED` | полный лог — `/tmp/accessdesk-hadoop-wordcount.log` (путь печатает demo.sh); `docker logs hadoop-nodemanager --tail 50`; `yarn logs -applicationId <id>` из RM |
| `hdfs: command not found` | команды выполняются внутри контейнеров; руками: `docker exec -it hadoop-namenode hdfs dfs -ls /` |
| OOM / WSL тормозит | `docker stats`; `bash tools/hadoop/down.sh`; при необходимости `docker stop jenkins nexus`, затем `docker start` |

Первый запуск — самый рискованный (неизвестно, как поведёт себя конкретная
сборка образа и хватит ли памяти). Если `up.sh`/`demo.sh` упадут — пришли
вывод: в нём уже будут последние логи контейнеров, поправим конфиг.

## Ограничения (честно)

- Один NameNode → **SPOF** (HA Standby+JournalNodes не настраивали); один
  NodeManager — отказ DataNode переживаем, но вычислительной мощности нет.
- Без Kerberos: **небезопасный** Hadoop, только учебная лаборатория; слушает
  лишь `127.0.0.1`. В продакшене — Kerberos, ACL, шифрование.
- Блок 1 МиБ — для наглядности (в проде 128 МиБ).
- Hadoop не входит в CI/CD и в k3s; приложение AccessDesk им не пользуется.
