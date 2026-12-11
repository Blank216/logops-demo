# LogOps 访问日志分析服务

在 Linux 上用 Bash 分析 Nginx 日志，用 Docker Compose 部署单容器报告服务。看板直接读取 CSV，无需数据库或外网。

## 从克隆到访问

在老师指定的工作区克隆仓库，进入项目。请使用本组账号，确认能访问 Docker、Compose v2 和本地 Nginx Alpine 镜像。首次初始化会读取 COMPOSE_PROJECT_NAME 与 WEB_PORT，缺少时按提示输入老师分配的项目名和端口。复用已有 .env 时请核对屏幕输出。优先使用 nginx:alpine，其次使用课堂预装的 nginx:1.25-alpine。

```bash
./init.sh
./analyze.sh --log data/logs/sample.log --top 10 --out out
./deploy.sh --sample
```

在电脑浏览器打开 http://服务器公网地址:本组端口/ 。服务器终端的 127.0.0.1 仅供本机自测。首次部署前确认老师允许写本用户的 crontab，默认需要正在运行的 cron 或 crond。若不允许或仅演示 Web，第三条改用 `./deploy.sh --sample --no-cron`，不会新增或删除任务。样例参数只影响本次部署，定时报表仍优先分析实时日志。详细演示见 [命令卡](DEMO.txt)。原设计报告和截图记录的是 Linux 验收，云端需单独验证。

## 脚本和数据

| 命令 | 用途 |
|---|---|
| `./init.sh` | 检查依赖，创建目录和 10 万行样例，首次生成权限为 600 的 `.env` |
| `./analyze.sh --log FILE [--top N] [--out DIR]` | 从 Nginx common 或 combined 日志生成 `report.md` 和 `summary.csv` |
| `./deploy.sh` | 离线构建、等待 Web 健康、出报告并注册 cron。失败时尝试恢复原容器 |
| `./check.sh [--disk N] [--mem N]` | 检查磁盘、内存、容器和 HTTP 端口。任何告警写入 `out/alert.log`，返回 1 |
| `./deliver.sh` | 串行执行初始化和部署 |
| `./deliver.sh --check` / `--report` | 定时任务入口，也可手动触发 |
| `./deliver.sh --install-cron` / `--remove-cron` | 安装或撤回该目录的 cron 任务，保留用户的其他任务 |

五个脚本均支持 `--help`。错误用法返回 2。成功返回 0，运行错误返回非零。分析的三个路径按调用者的目录解释。默认报告目录是仓库的 `out/`。

- `data/logs/access.log` 是 Nginx 实时日志。部署和 cron 在实时日志为空时用 `sample.log` 演示。健康探针不记入访问日志。
- `out/report.md` 展示总请求、独立 IP、TOP URL、各 HTTP 状态码、逐条 5xx 和 24 小时趋势。`out/summary.csv` 是带 UTF-8 BOM 的 CSV。时段以原日志当地小时统计，URL 保留查询串，访问次数相同时按 URL 字节序排序。
- `out/cron.log` 记录每 5 分钟巡检和每天 服务器本地时间 01:10 的报告任务输出。离线运行无需外部服务。
- 用 `.env` 设置两个端口、Compose 项目名和基础镜像。随机密码是课程要求的预留值，当前没有数据库或登录模块。报告供受信任的课程演示网络查看，请使用样例或脱敏日志。
- 用 `docker compose down` 停止服务。若同时结束定时巡检，执行 `./deliver.sh --remove-cron`。同机运行多个副本时，给每个副本配置不同的 `COMPOSE_PROJECT_NAME` 和 `WEB_PORT`。

## 验收步骤

| 项目 | Linux 验收 |
|---|---|
| 仓库和权限 | `git log --oneline -5`，`git ls-files -s`，五个主脚本模式为 `100755` |
| 初始化与依赖 | 连跑两次 `./init.sh`，对比 `sha256sum .env`，第二次提示“已存在，跳过”。用缺少 Docker 的 PATH 验证返回 1 |
| 参数 | `./analyze.sh --help`，执行 `./analyze.sh --log` 后 `echo $?` 应为 2 |
| 指标 | `wc -l < data/logs/sample.log` 得 100000。`cut -d' ' -f1 data/logs/sample.log | sort -u | wc -l` 得 500。`awk '$9 ~ /^5/ {n++} END {print n+0}' data/logs/sample.log` 得 5000 |
| 文件 | 查看 `out/report.md` 六类指标，用 Excel 打开或导入 `out/summary.csv` |
| 镜像、身份和健康 | `docker compose config -q`，`docker compose images`，`docker compose exec -T web whoami`，`docker compose ps`，在浏览器打开首页和 `/healthz` |
| 持久化 | `docker inspect "$(docker compose ps -q web)" --format '{{json .Mounts}}'`。访问首页后记录日志与报告哈希，再重启、等到健康并重新计算 |
| 告警 | `docker compose stop web`，运行 `./check.sh` 后查看退出码 1 和 `tail out/alert.log`，最后执行 `docker compose start web` 恢复 |
| 一键部署 | 在新克隆中执行 `time ./deliver.sh`，检查首页、两份报告、`crontab -l`；必要时先停止原运行实例以释放端口 |

## 演示

| 操作 |
|---|
| 展示 clone、`git log`、目录和上方三条命令 |
| 两次初始化、比较 `.env` 哈希 |
| 分析样例，打开两份报告，抽查总量、独立 IP、5xx |
| 部署至 healthy，打开浏览器与健康端点 |
| 停容器，检查返回码和告警，重新部署 |
| 展示挂载与持久化，说明脚本职责、单 Web 容器和磁盘/内存阈值的选择 |

设计、问题复盘、验收证据和答辩要点见 [设计报告](docs/design-report.md)。

## 小组分工表

姓名、学号和工作量由小组按实际贡献填写。

| 姓名 | 学号 | 角色 | 负责模块 |
|---|---|---|---|
| 待填写 | 待填写 | 组长 / 架构 | 需求、进度与集成 |
| 待填写 | 待填写 | 脚本开发 A | 初始化、部署和回滚 |
|  | 待填写 | 脚本开发 B | 日志分析与报表 |
| 待填写 | 待填写 | 容器与镜像 | Dockerfile、Compose、持久化 |
| 待填写 | 待填写 | 数据与巡检 | 样例、巡检和 cron |
| 待填写 | 待填写 | 测试与文档 | 验收、报告、演示 |
