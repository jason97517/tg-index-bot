#!/bin/bash
# ============================================================
# Telegram 索引 Bot - AWS Lightsail 部署脚本
# 适用于 Ubuntu 22.04 / 20.04
# ============================================================

set -e

echo "=========================================="
echo "  Telegram 索引 Bot - 部署脚本"
echo "=========================================="

# ---- 配置区 (请修改以下变量) ----
BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
ADMIN_IDS="${ADMIN_TELEGRAM_IDS:-}"
APP_DIR="/opt/tg-index-bot"
NODE_VERSION="20"

# ---- 颜色 ----
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ---- 检查 root 权限 ----
if [ "$EUID" -ne 0 ]; then
  error "请以 root 用户运行此脚本: sudo bash deploy.sh"
  exit 1
fi

# ---- 检查 Bot Token ----
if [ -z "$BOT_TOKEN" ]; then
  warn "未设置 TELEGRAM_BOT_TOKEN 环境变量"
  read -p "请输入 Telegram Bot Token: " BOT_TOKEN
  if [ -z "$BOT_TOKEN" ]; then
    error "Bot Token 不能为空"
    exit 1
  fi
fi

if [ -z "$ADMIN_IDS" ]; then
  warn "未设置 ADMIN_TELEGRAM_IDS"
  read -p "请输入管理员 Telegram ID (多个用逗号分隔, 可跳过): " ADMIN_IDS
fi

# ---- 1. 系统更新 ----
info "更新系统包..."
apt-get update -qq
apt-get upgrade -y -qq

# ---- 2. 安装 Node.js ----
if ! command -v node &> /dev/null; then
  info "安装 Node.js ${NODE_VERSION}..."
  curl -fsSL https://deb.nodesource.com/setup_${NODE_VERSION}.x | bash -
  apt-get install -y nodejs
else
  info "Node.js 已安装: $(node -v)"
fi

# ---- 3. 安装 PM2 ----
if ! command -v pm2 &> /dev/null; then
  info "安装 PM2 进程管理器..."
  npm install -g pm2
else
  info "PM2 已安装"
fi

# ---- 4. 创建应用目录 ----
info "创建应用目录: ${APP_DIR}"
mkdir -p ${APP_DIR}

# ---- 5. 复制项目文件 ----
info "复制项目文件..."
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# 如果是从项目根目录运行
if [ -f "${SCRIPT_DIR}/package.json" ]; then
  cp -r ${SCRIPT_DIR}/src ${APP_DIR}/
  cp ${SCRIPT_DIR}/package.json ${APP_DIR}/
  cp ${SCRIPT_DIR}/tsconfig.json ${APP_DIR}/
  cp ${SCRIPT_DIR}/next.config.ts ${APP_DIR}/
  cp ${SCRIPT_DIR}/postcss.config.mjs ${APP_DIR}/
  cp ${SCRIPT_DIR}/components.json ${APP_DIR}/ 2>/dev/null || true
  cp -r ${SCRIPT_DIR}/public ${APP_DIR}/ 2>/dev/null || true
  cp -r ${SCRIPT_DIR}/scripts ${APP_DIR}/ 2>/dev/null || true
else
  error "未找到 package.json，请在项目根目录运行此脚本"
  exit 1
fi

# ---- 6. 安装依赖 ----
info "安装项目依赖..."
cd ${APP_DIR}
npm install -g pnpm
pnpm install --frozen-lockfile 2>/dev/null || pnpm install

# ---- 7. 构建项目 ----
info "构建项目..."
pnpm next build
pnpm tsup src/server.ts --format cjs --platform node --target node20 --outDir dist --no-splitting --no-minify 2>/dev/null || true

# ---- 8. 创建环境变量文件 ----
info "配置环境变量..."
cat > ${APP_DIR}/.env << EOF
TELEGRAM_BOT_TOKEN=${BOT_TOKEN}
ADMIN_TELEGRAM_IDS=${ADMIN_IDS}
COZE_PROJECT_ENV=PROD
PORT=3000
NODE_ENV=production
EOF

chmod 600 ${APP_DIR}/.env

# ---- 9. 创建 systemd 服务 (备选) ----
info "创建 PM2 配置..."
cat > ${APP_DIR}/ecosystem.config.js << EOF
module.exports = {
  apps: [{
    name: 'tg-index-bot',
    script: 'dist/server.js',
    cwd: '${APP_DIR}',
    instances: 1,
    autorestart: true,
    watch: false,
    max_memory_restart: '500M',
    env: {
      NODE_ENV: 'production',
      PORT: 3000
    },
    env_file: '${APP_DIR}/.env'
  }]
}
EOF

# ---- 10. 启动服务 ----
info "启动服务..."
cd ${APP_DIR}
pm2 delete tg-index-bot 2>/dev/null || true
pm2 start ecosystem.config.js
pm2 save
pm2 startup -y 2>/dev/null || true

# ---- 11. 配置防火墙 ----
info "配置防火墙..."
ufw allow 3000/tcp 2>/dev/null || warn "ufw 未启用"

# ---- 完成 ----
echo ""
echo "=========================================="
echo -e "  ${GREEN}部署完成!${NC}"
echo "=========================================="
echo ""
echo "  Web 面板:  http://$(curl -s ifconfig.me 2>/dev/null || echo 'YOUR_IP'):3000"
echo "  Bot Token: ${BOT_TOKEN:0:10}..."
echo "  管理员ID:  ${ADMIN_IDS:-未设置}"
echo ""
echo "  常用命令:"
echo "    pm2 status          # 查看状态"
echo "    pm2 logs tg-index-bot  # 查看日志"
echo "    pm2 restart tg-index-bot  # 重启服务"
echo ""
echo "  如需配置域名, 请设置 Nginx 反向代理到 localhost:3000"
echo "=========================================="
