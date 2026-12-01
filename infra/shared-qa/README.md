# Coupon-Go 共享业务联调

带普通登录的独立环境。买家、收银员和平台财务用不同会话访问同一 PostgreSQL 数据库。订单、退款、佣金和返现都是测试数据。现有公网试用仍按浏览器隔离。

## 访问 GCP

API 和 Web 在同一台 GCP VM 的 `127.0.0.1:18762`，数据库在该 VM 的 `127.0.0.1:18763`。用已有 SSH 权限开本地转发，再访问 `http://127.0.0.1:18762/`。各测试人员分别建隧道，共用测试订单和数据。先用独立浏览器会话登录；同一浏览器配置下的普通标签页共享登录状态。

当前工作区的连接入口：

```sh
bash 'work/pr72-expiry-20261127/host.sh' -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:18762:127.0.0.1:18762 -N
```

测试账号放在 `seed_accounts.py`，服务端密码由运维从 `/opt/coupongo-shared-qa/accounts.env` 通过团队密钥渠道分发。买家选择普通邮箱登录；收银员从「企業服務」进入商家版；财务角色从菜单进入「管理後台」。买家可用样例套餐 `1`，店员拥有该套餐所属门店的收银权限。

## 复建

1. 准备私有 PostgreSQL 库 `coupon_go_shared_qa`，留独立的数据目录。现有 GCP 实例使用 `coupongo-shared-qa-db` 容器与同名存储卷，镜像为主机已有的 `postgres:16-bookworm`。
2. 用测试环境独立配置启动后端。设置 `APP_ENV=dev`、`SEED_ON_STARTUP=0`、`SCHEDULER_ENABLED=0`、`CASHBACK_ENABLED=1`、`STRIPE_CONNECT_ENABLED=1`，搭配独立的 `DATABASE_URL`、`SECRET_KEY`、`UPLOAD_DIR` 和 `MERCHANT_FILE_DIR`。模拟付款需要留空 Stripe 密钥。使用此前端所服务的本地地址配置 `CORS_ORIGINS`。
3. 准备 Web 文件后，从 `apps/api` 用同一 Python 环境执行 `python -m alembic upgrade head`。然后在 `PYTHONPATH` 指向 `apps/api` 时运行 `infra/shared-qa/seed.py`。为 `CUSTOMER`、`MERCHANT`、`CASHIER`、`FINANCE`、`ADMIN` 分别提供 `QA_<角色>_PASSWORD`。重跑种子脚本会轮换测试账号密码并撤销其现有会话。
4. 从 `apps/mobile` 运行以下构建。把 `COUPON_WEB_DIR` 指向完整构建目录，用 `uvicorn app.main:app --host 127.0.0.1 --port 18762` 启动。GCP 上由 `coupongo-shared-qa.service` 管理。

```sh
flutter build web --release --no-pub --pwa-strategy=none \
  '--dart-define=API_BASE_URL=' --dart-define=COUPON_CASHBACK_ENABLED=true
```

## 跑一笔共享交易

在服务端或隧道一侧，把买家、收银员、财务的测试密码注入进程环境，再运行：

```sh
python infra/shared-qa/check_journey.py --port 18762 --package-id 1
```

脚本通过三个独立 HTTP 客户端登录，然后按顺序下单、模拟付款、预核销、核销并重放、生成或读取结算单、撤销并重放、买家退款。核对库存、券状态、积分余额、返现明细和财务的佣金冲回。联调过程中请让该样例套餐的人工交易与脚本分开运行，避免干扰库存和余额的前后差额检查。成功会输出关联 ID 和金额。失败后用原角色查看已产生的测试订单，按当前状态处理；历史记录留在 QA 库以便排查。
