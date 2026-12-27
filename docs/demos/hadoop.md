# Демо Hadoop: HDFS, репликация, WordCount на YARN, отказ DataNode

> Черновик-сценарий для показа. Заполняется фактическими выводами после
> `bash tools/hadoop/up.sh`, `demo.sh`, `ha-demo.sh`. Устройство и запуск —
> [docs/hadoop.md](../hadoop.md).

## Что показываем (5 минут)

1. **Кластер из 5 контейнеров** (`docker compose ps`): NameNode, два DataNode,
   ResourceManager, NodeManager.
2. **Кладём файл в HDFS и смотрим блоки** — `demo.sh` шаги 3–4: файл ~2.3 МБ
   разбит на 3 блока по 1 МиБ, каждый блок — на двух DataNode (репликация 2).
3. **WordCount на YARN** — шаги 5–7: задача уходит в ResourceManager,
   ApplicationMaster запускает map/reduce, результат в HDFS, `_SUCCESS`,
   `yarn application -list -appStates FINISHED` показывает приложение.
4. **Отказ DataNode** — `ha-demo.sh`: останавливаем `hadoop-datanode1`,
   NameNode через ~50 с видит одного живого DataNode; файл по-прежнему
   читается целиком; `fsck` показывает under-replicated блоки; поднимаем
   DataNode, репликация возвращается к 2.0.
5. **UI** (по желанию, из браузера Windows): http://localhost:9870
   (NameNode → Datanodes: 2 живых, Utilities → Files → /demo/output/wc) и
   http://localhost:8088 (ResourceManager → Applications → FINISHED).

## Фактические выводы (будут вписаны после прогона)

- [ ] `up.sh` → `HDFS готов: NameNode + 2 DataNode`, `YARN готов`
- [ ] `fsck`: `Status: HEALTHY`, `Total blocks: 3`, `Average block replication: 2.0`
- [ ] WordCount: `WordCount: SUCCESS`, топ слов, `FINISHED`
- [ ] `ha-demo.sh`: при одном DataNode файл читается, `Under-replicated blocks`,
      после возврата `Live datanodes (2)` и репликация 2.0
- [ ] `docker stats --no-stream`: сколько памяти съедают контейнеры

## Команды

```bash
cd ~/accessdesk
bash tools/hadoop/up.sh
bash tools/hadoop/demo.sh
bash tools/hadoop/ha-demo.sh
# посмотреть глазами в браузере Windows:
#   http://localhost:9870/   http://localhost:8088/
bash tools/hadoop/down.sh
```

Полный лог WordCount сохраняется в `/tmp/accessdesk-hadoop-wordcount.log`
(на хосте WSL); путь печатает `demo.sh` в шаге 5. Если задача упала — там
будет стек ошибки ApplicationMaster/контейнера, а также
`docker logs hadoop-nodemanager --tail 50`.

## Ограничения

Один NameNode (SPOF), без Kerberos, порты только на 127.0.0.1; блок 1 МиБ —
учебный; не входит в k3s и CI/CD AccessDesk.
