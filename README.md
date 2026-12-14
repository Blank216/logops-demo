# LogOps 访问日志分析服务

LogOps 用 Bash 和 AWK 分析 Nginx 访问日志，生成 Markdown 报告和 CSV 数据表。浏览器端的看板读取 CSV，展示请求量、独立 IP、热门路径、错误比例和分时访问趋势。遇到服务中断，巡检脚本会记录异常并返回非零退出码。

公开提交按教学阶段重排，原始日期见提交正文。

## 设计原理

项目把日志分析放在 Linux 宿主机上，把网页服务放在一个 Nginx 容器中。两端通过挂载目录交换文件。这样既能直接用命令行核对原始记录，也能让浏览器查看同一批统计结果，无需维护数据库和后端 API。

```text
用户请求 → Nginx → data/logs/access.log ─┐
                                        ├→ analyze.sh → out/report.md   → 阅读明细
样例生成器 ──────→ data/logs/sample.log ─┘              → out/summary.csv → 网页看板
```

每次分析只读取一份日志。看板展示最近一次分析的结果，新增请求要等下次分析后才会计入。健康探针访问 `/healthz` 时不写入访问日志，避免巡检流量影响统计。

## 快速开始

使用 Linux x86_64 主机，准备 Git、Bash、AWK、gzip、sha256sum、curl、flock、ss 等工具。当前用户需能访问 Docker 和 Compose v2。默认部署还需要可用的 crontab 和运行中的 cron 或 crond 服务。

### 1. 克隆仓库并导入镜像

```bash
git clone https://github.com/Blank216/logops-demo.git logops
cd logops
bash offline/load.sh
```

仓库包含 Linux amd64 的 `nginx:alpine` 镜像分卷。导入脚本先核对每个分卷的 SHA256，再合并解压并交给 Docker 加载。镜像 ID 相同会跳过导入，同名但 ID 不同会停止，避免覆盖其他组的镜像。完成克隆后，导入和构建均可离线进行。

### 2. 初始化、分析与部署

```bash
./init.sh
./analyze.sh --log data/logs/sample.log --top 10 --out out
./deploy.sh --sample
```

首次初始化会读取环境变量，缺少时按提示输入项目名和分配端口。多组共用服务器时，每组应使用独立的项目名和宿主机端口。已有 `.env` 会保留，重复初始化不会重置密码。

- `COMPOSE_PROJECT_NAME` 决定镜像、容器、网络和卷的命名前缀。
- `WEB_PORT` 是浏览器访问的宿主机端口，映射到容器内的 `CONTAINER_PORT`，后者默认是 8080。
- `PUBLIC_HOST` 可填公网 IPv4 或域名，不带协议和端口，仅用于拼接部署提示。留空时显示 `http://<公网地址>:分配端口/`，不会联网查询地址。
- `BASE_IMAGE` 默认为 `nginx:alpine`。`APP_PASSWORD` 是预留值，当前看板没有登录功能。请限制访问范围，使用样例或脱敏日志。

使用 `--sample` 可以在重复部署时继续展示十万行样例。若不安装定时任务，将第三条命令换成 `./deploy.sh --sample --no-cron`，已有任务不受影响。完成镜像导入后也可运行 `./deliver.sh`，自动执行初始化和默认部署。

### 3. 查看运行结果

```bash
docker compose ps
./check.sh
```

容器状态应为 `healthy`。用浏览器打开 `http://服务器地址:分配端口/`，例如宿主机端口为 8080 时，可在服务器上执行 `curl -fsS http://127.0.0.1:8080/healthz`，预期返回 `ok`。

## 各角色负责的功能与实现

### 组长 / 架构

按日志输入、统计分析、报表发布和巡检四个环节划分任务，统一脚本参数、目录和退出码。分析脚本只需接收日志路径并写出两份约定格式的文件，网页开发和日志分析就能分别测试。集成时用同一份样例核对终端统计、报表和网页上的数字。

### 脚本开发 A

`init.sh` 检查依赖与 Docker 权限，准备目录，校验项目名和端口，首次创建权限为 600 的 `.env`。`deploy.sh` 在构建前核对项目归属，在新项目首次部署时检查端口占用。服务通过健康检查后，脚本先将报告写入临时目录，再发布到 `out/`。若更新容器后部署失败，脚本会尝试用旧镜像和配置恢复服务。

### 脚本开发 B

`analyze.sh` 用 AWK 从 Nginx common 或 combined 格式的日志中提取 IP、请求路径、时间和状态码。脚本跳过并统计无效行，按 IP 去重，用排序和计数得到访问量最高的路径。URL 保留查询串，访问次数相同时按 URL 字节序排列。

`out/report.md` 包含请求总量与有效性、独立 IP、热门 URL、状态码分布、5xx 明细和小时趋势。5xx 明细保留原始行号，便于回查。小时统计把日志当地时间相同小时的请求汇总到一起。`out/summary.csv` 带 UTF-8 BOM，供看板读取和电子表格导入。

### 容器与镜像

`Dockerfile` 将网页、配置模板和启动脚本打入镜像，用非 root 的 nginx 用户运行服务。`compose.yml` 定义端口映射、项目网络、挂载和健康检查。容器内用 wget 检测服务，部署脚本在 Compose 等待健康状态后再用 curl 检查宿主机端口。

| 宿主机目录或卷 | 容器内路径 | 用途 |
|---|---|---|
| `./data/logs` | `/var/log/logops` | 可写，保存访问日志 |
| `./out` | `/usr/share/nginx/html/report` | 只读，供网页读取报告和 CSV |
| `./conf` | `/etc/logops` | 只读，提供配置文件 |
| `report-history` | `/var/lib/logops/history` | 命名卷，按批次保存历史报告和 CSV |

容器启动时优先读取挂载目录中的 `nginx.conf.template`，文件缺失时使用镜像内的模板。修改模板后执行 `docker compose restart web` 生效。网页与启动脚本仍在构建时复制，修改后需要重新部署。

#### 历史报表

部署脚本发布最新报表时，把 Markdown 和 CSV 复制到同一批次目录，以 UTC 时间和随机后缀命名。首次部署前的分析只写宿主机。成功部署后，手动分析到本项目的 `out/` 和定时报表也会尝试归档。Web 停止时仍保留最新文件，并提示归档失败。自定义输出目录不归档。

```bash
docker compose exec -T web ls -R /var/lib/logops/history
```

历史文件不通过网页公开，也不会自动清理。请关注磁盘容量。`docker compose down` 保留历史卷，`docker compose down -v` 会删除它。

### 数据与巡检

`conf/generate-sample.awk` 生成可重复验证的十万行日志。20 个路径按固定权重分配，前两名分别为 18000 和 13500 次。按小时分配请求，凌晨 4 时最低，晚间 20 时最高。普通初始化会复用现有样例；更新旧项目后执行 `./init.sh --refresh-sample` 备份并重新生成样例，再运行 `./deploy.sh --sample`。`check.sh` 检查磁盘、内存、容器状态和 HTTP 健康端点。磁盘与内存的默认告警阈值分别为 80% 和 90%，可用 `--disk`、`--mem` 调整。发现异常时写入 `out/alert.log` 并返回 1。

`deliver.sh` 用绝对路径注册当前用户的定时任务，输出追加到 `out/cron.log`。每 5 分钟执行一次巡检，每天按服务器本地时间 01:10 生成报告。默认部署和定时报表优先使用非空的 `access.log`，否则读取样例。

| 操作 | 命令 |
|---|---|
| 手动巡检或更新报表 | `./deliver.sh --check` 或 `./deliver.sh --report` |
| 安装或移除本目录的任务 | `./deliver.sh --install-cron` 或 `./deliver.sh --remove-cron` |
| 查看当前用户的定时任务 | `crontab -l` |

### 测试与文档

根据样例的已知分布和实际服务状态编写验收清单。先验证脚本能重复执行，再独立统计原始日志，与报表和看板对照。最后模拟故障，确认告警、恢复和持久化均符合预期。

| 验收项 | 验证方法与预期结果 |
|---|---|
| 初始化 | 连续执行两次 `./init.sh`，每次运行后执行 `sha256sum .env`，两次结果应一致 |
| 参数处理 | 执行 `./analyze.sh --log` 后立即执行 `echo $?`，缺少参数值应返回 2 |
| 日志总量 | `wc -l < data/logs/sample.log` 应输出 100000 |
| 独立 IP | `cut -d' ' -f1 data/logs/sample.log \| sort -u \| wc -l` 应输出 500 |
| 状态码 | 样例应有 85000 次 200、10000 次 404 和 5000 次 500，5xx 占比为 5% |
| 服务身份 | `docker compose exec -T web whoami` 应输出 `nginx` |
| 故障与恢复 | 在练习环境执行 `docker compose stop web`，巡检应返回 1。执行 `docker compose start web`，等待健康后再巡检，其他指标正常时返回 0 |
| 持久化 | 重启前后分别运行 `sha256sum data/logs/sample.log out/report.md out/summary.csv`，期间未重新分析时，三项哈希应分别一致 |

## 小组分工

一人可兼任多个岗位，每个岗位均需有人负责。

| 角色 | 主要职责 | 对应模块 |
|---|---|---|
| 组长 / 架构 | 拆分任务、把控进度、评审提交、对外沟通 | 整体 |
| 脚本开发 A | init.sh、deploy.sh 与参数解析、错误处理 | M1、M5 |
| 脚本开发 B | analyze.sh 的指标算法与报表格式 | M2 |
| 容器与镜像 | Dockerfile、compose.yml、卷与网络、健康检查 | M3、M4 |
| 数据与巡检 | 日志准备、check.sh、crontab、告警规则 | M5 |
| 测试与文档 | 验收清单逐项测试、README、报告、演示材料 | 全部 |

### 成员分工表

| 姓名 | 学号 | 角色 | 负责模块 |
|---|---|---|---|
| 库振超 | | 组长 / 架构 | 整体 |
| 屈林钢 | | 脚本开发 A | M1、M5 |
| 李佳媛 | | 脚本开发 B | M2 |
| 徐睿鸿 | | 容器与镜像 | M3、M4 |
| 刘宇欣 | | 数据与巡检 | M5 |
| 谢冀鑫 | | 测试与文档 | 全部 |
| 库振超 | | 测试与文档 | 全部 |
