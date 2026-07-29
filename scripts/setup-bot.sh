#!/bin/bash
# ============================================================
# Telegram 索引 Bot - Lightsail 一键部署脚本
# 适用于 Ubuntu 22.04 / 20.04
# ============================================================

set -e

echo "=========================================="
echo "  Telegram 索引 Bot - 一键部署"
echo "=========================================="

# ---- 配置区 ----
BOT_TOKEN="8948752567:AAELL7nXgNrz_VOHcpd1dYEbMOExiFrGmog"
ADMIN_IDS=""
APP_DIR="/opt/tg-index-bot"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

if [ "$EUID" -ne 0 ]; then
  error "请以 root 运行: sudo bash setup-bot.sh"
  exit 1
fi

# ---- 1. 系统更新 ----
info "更新系统包..."
apt-get update -qq
apt-get upgrade -y -qq

# ---- 2. 安装 Node.js 20 ----
if ! command -v node &> /dev/null; then
  info "安装 Node.js 20..."
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  apt-get install -y nodejs
else
  info "Node.js 已安装: $(node -v)"
fi

# ---- 3. 安装 pnpm 和 pm2 ----
info "安装 pnpm 和 pm2..."
npm install -g pnpm pm2

# ---- 4. 创建应用目录 ----
info "创建应用目录: ${APP_DIR}"
mkdir -p ${APP_DIR}
cd ${APP_DIR}

# ---- 5. 创建 package.json ----
info "创建 package.json..."
cat > package.json << 'PKGJSON'
{
  "name": "tg-index-bot",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "dev": "tsx watch src/server.ts",
    "build": "next build && tsup src/server.ts --format cjs --platform node --target node20 --outDir dist --no-splitting --no-minify",
    "start": "node dist/server.js"
  },
  "dependencies": {
    "better-sqlite3": "^11.0.0",
    "grammy": "^1.30.0",
    "next": "^15.0.0",
    "react": "^19.0.0",
    "react-dom": "^19.0.0"
  },
  "devDependencies": {
    "@types/better-sqlite3": "^7.6.0",
    "@types/node": "^20.0.0",
    "@types/react": "^19.0.0",
    "@types/react-dom": "^19.0.0",
    "tsup": "^8.0.0",
    "tsx": "^4.0.0",
    "typescript": "^5.0.0"
  }
}
PKGJSON

# ---- 6. 创建 tsconfig.json ----
info "创建 tsconfig.json..."
cat > tsconfig.json << 'TSCONFIG'
{
  "compilerOptions": {
    "target": "ES2017",
    "lib": ["dom", "dom.iterable", "esnext"],
    "allowJs": true,
    "skipLibCheck": true,
    "strict": true,
    "noEmit": true,
    "esModuleInterop": true,
    "module": "esnext",
    "moduleResolution": "bundler",
    "resolveJsonModule": true,
    "isolatedModules": true,
    "jsx": "preserve",
    "incremental": true,
    "plugins": [{"name": "next"}],
    "paths": {"@/*": ["./src/*"]}
  },
  "include": ["next-env.d.ts", "**/*.ts", "**/*.tsx", ".next/types/**/*.ts"],
  "exclude": ["node_modules"]
}
TSCONFIG

# ---- 7. 创建 next.config.ts ----
info "创建 next.config.ts..."
cat > next.config.ts << 'NEXTCONFIG'
import type { NextConfig } from 'next';

const nextConfig: NextConfig = {
  output: 'standalone',
};

export default nextConfig;
NEXTCONFIG

# ---- 8. 创建 .env ----
info "配置环境变量..."
cat > .env << EOF
TELEGRAM_BOT_TOKEN=${BOT_TOKEN}
ADMIN_TELEGRAM_IDS=${ADMIN_IDS}
COZE_PROJECT_ENV=PROD
PORT=3000
NODE_ENV=production
EOF
chmod 600 .env

# ---- 9. 创建源码目录 ----
info "创建源码文件..."
mkdir -p src/app/api/stats src/app/api/categories src/bot src/components/ui src/lib public

# ---- 10. 创建 database.ts ----
info "创建数据库模块..."
cat > src/bot/database.ts << 'DBTS'
import Database from 'better-sqlite3';
import path from 'path';

const DB_PATH = process.env.COZE_PROJECT_ENV === 'PROD'
  ? '/tmp/tg-index.db'
  : path.join(process.cwd(), 'data', 'tg-index.db');

let db: Database.Database;

export function getDb(): Database.Database {
  if (!db) {
    const fs = require('fs');
    const dir = path.dirname(DB_PATH);
    if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
    db = new Database(DB_PATH);
    db.pragma('journal_mode = WAL');
    db.pragma('foreign_keys = ON');
    initTables(db);
  }
  return db;
}

function initTables(db: Database.Database): void {
  db.exec(`CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY, telegram_id INTEGER UNIQUE NOT NULL,
    username TEXT, first_name TEXT, role TEXT DEFAULT 'user' CHECK(role IN ('user','contributor','admin')),
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS categories (
    id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL,
    description TEXT, icon TEXT, sort_order INTEGER DEFAULT 0
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS resources (
    id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, description TEXT,
    url TEXT, category_id INTEGER, submitted_by INTEGER NOT NULL,
    status TEXT DEFAULT 'pending' CHECK(status IN ('pending','approved','rejected')),
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP, updated_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (category_id) REFERENCES categories(id),
    FOREIGN KEY (submitted_by) REFERENCES users(telegram_id)
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS tags (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL)`);
  db.exec(`CREATE TABLE IF NOT EXISTS resource_tags (
    resource_id INTEGER NOT NULL, tag_id INTEGER NOT NULL,
    PRIMARY KEY (resource_id, tag_id),
    FOREIGN KEY (resource_id) REFERENCES resources(id) ON DELETE CASCADE,
    FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE
  )`);
  db.exec(`CREATE VIRTUAL TABLE IF NOT EXISTS resources_fts USING fts5(title, description, tags, content='resources', content_rowid='id')`);
  db.exec(`CREATE TRIGGER IF NOT EXISTS resources_ai AFTER INSERT ON resources BEGIN
    INSERT INTO resources_fts(rowid, title, description, tags) VALUES (new.id, new.title, new.description,
      (SELECT GROUP_CONCAT(t.name, ' ') FROM tags t JOIN resource_tags rt ON t.id = rt.tag_id WHERE rt.resource_id = new.id));
  END`);
  db.exec(`CREATE TRIGGER IF NOT EXISTS resources_ad AFTER DELETE ON resources BEGIN DELETE FROM resources_fts WHERE rowid = old.id; END`);
  db.exec(`CREATE TRIGGER IF NOT EXISTS resources_au AFTER UPDATE ON resources BEGIN
    DELETE FROM resources_fts WHERE rowid = old.id;
    INSERT INTO resources_fts(rowid, title, description, tags) VALUES (new.id, new.title, new.description,
      (SELECT GROUP_CONCAT(t.name, ' ') FROM tags t JOIN resource_tags rt ON t.id = rt.tag_id WHERE rt.resource_id = new.id));
  END`);

  const count = (db.prepare('SELECT COUNT(*) as c FROM categories').get() as { c: number }).c;
  if (count === 0) {
    const insert = db.prepare('INSERT INTO categories (name, description, icon, sort_order) VALUES (?, ?, ?, ?)');
    const defaults: [string, string, string, number][] = [
      ['群组', 'Telegram 群组资源', '', 1], ['频道', 'Telegram 频道资源', '📢', 2],
      ['视频', '视频资源', '🎬', 3], ['音乐', '音乐资源', '', 4],
      ['工具', '工具与软件', '🔧', 5], ['学习', '学习资料', '📚', 6], ['其他', '其他资源', '', 7],
    ];
    const insertMany = db.transaction((items: [string, string, string, number][]) => {
      for (const item of items) insert.run(...item);
    });
    insertMany(defaults);
  }
}

export interface Resource {
  id: number; title: string; description: string | null; url: string | null;
  category_id: number | null; submitted_by: number; status: 'pending' | 'approved' | 'rejected';
  created_at: string; updated_at: string; category_name?: string; tags?: string[]; submitter_name?: string;
}

export function searchResources(query: string, limit = 10): Resource[] {
  const d = getDb();
  type RawRow = Omit<Resource, 'tags'> & { tags: string | null };
  const rows = d.prepare(`SELECT r.*, c.name as category_name,
    (SELECT GROUP_CONCAT(t.name, ',') FROM tags t JOIN resource_tags rt ON t.id = rt.tag_id WHERE rt.resource_id = r.id) as tags
    FROM resources r LEFT JOIN categories c ON r.category_id = c.id
    WHERE r.id IN (SELECT rowid FROM resources_fts WHERE resources_fts MATCH ?) AND r.status = 'approved'
    ORDER BY r.created_at DESC LIMIT ?`).all(query + '*', limit) as RawRow[];
  return rows.map(r => ({ ...r, tags: r.tags ? r.tags.split(',') : [] }));
}

export function addResource(title: string, description: string | null, url: string | null,
  categoryId: number | null, submittedBy: number, tagNames: string[] = []): number {
  const d = getDb();
  const result = d.prepare('INSERT INTO resources (title, description, url, category_id, submitted_by) VALUES (?, ?, ?, ?, ?)').run(title, description, url, categoryId, submittedBy);
  const resourceId = result.lastInsertRowid as number;
  if (tagNames.length > 0) {
    const insertTag = d.prepare('INSERT OR IGNORE INTO tags (name) VALUES (?)');
    const getTag = d.prepare('SELECT id FROM tags WHERE name = ?');
    const insertRelation = d.prepare('INSERT INTO resource_tags (resource_id, tag_id) VALUES (?, ?)');
    for (const tagName of tagNames) {
      const trimmed = tagName.trim().toLowerCase();
      if (!trimmed) continue;
      insertTag.run(trimmed);
      const tag = getTag.get(trimmed) as { id: number };
      insertRelation.run(resourceId, tag.id);
    }
    d.prepare('DELETE FROM resources_fts WHERE rowid = ?').run(resourceId);
    d.prepare('INSERT INTO resources_fts(rowid, title, description, tags) VALUES (?, ?, ?, ?)').run(resourceId, title, description || '', tagNames.join(' '));
  }
  return resourceId;
}

export function approveResource(id: number): boolean { return (getDb().prepare("UPDATE resources SET status = 'approved', updated_at = CURRENT_TIMESTAMP WHERE id = ?").run(id).changes) > 0; }
export function rejectResource(id: number): boolean { return (getDb().prepare("UPDATE resources SET status = 'rejected', updated_at = CURRENT_TIMESTAMP WHERE id = ?").run(id).changes) > 0; }
export function deleteResource(id: number): boolean { return (getDb().prepare('DELETE FROM resources WHERE id = ?').run(id).changes) > 0; }

export function getPendingResources(limit = 10): Resource[] {
  const d = getDb();
  type RawRow = Omit<Resource, 'tags'> & { tags: string | null };
  const rows = d.prepare(`SELECT r.*, c.name as category_name,
    (SELECT GROUP_CONCAT(t.name, ',') FROM tags t JOIN resource_tags rt ON t.id = rt.tag_id WHERE rt.resource_id = r.id) as tags,
    (SELECT u.username FROM users u WHERE u.telegram_id = r.submitted_by) as submitter_name
    FROM resources r LEFT JOIN categories c ON r.category_id = c.id WHERE r.status = 'pending'
    ORDER BY r.created_at ASC LIMIT ?`).all(limit) as RawRow[];
  return rows.map(r => ({ ...r, tags: r.tags ? r.tags.split(',') : [] }));
}

export function getCategories() {
  return getDb().prepare(`SELECT c.id, c.name, c.description, c.icon,
    (SELECT COUNT(*) FROM resources r WHERE r.category_id = c.id AND r.status = 'approved') as count
    FROM categories c ORDER BY c.sort_order ASC`).all() as { id: number; name: string; description: string | null; icon: string | null; count: number }[];
}

export function getResourcesByCategory(categoryId: number, limit = 10): Resource[] {
  const d = getDb();
  type RawRow = Omit<Resource, 'tags'> & { tags: string | null };
  const rows = d.prepare(`SELECT r.*, c.name as category_name,
    (SELECT GROUP_CONCAT(t.name, ',') FROM tags t JOIN resource_tags rt ON t.id = rt.tag_id WHERE rt.resource_id = r.id) as tags
    FROM resources r LEFT JOIN categories c ON r.category_id = c.id
    WHERE r.category_id = ? AND r.status = 'approved' ORDER BY r.created_at DESC LIMIT ?`).all(categoryId, limit) as RawRow[];
  return rows.map(r => ({ ...r, tags: r.tags ? r.tags.split(',') : [] }));
}

export function getOrCreateUser(telegramId: number, username: string | undefined, firstName: string | undefined): void {
  getDb().prepare(`INSERT INTO users (telegram_id, username, first_name) VALUES (?, ?, ?)
    ON CONFLICT(telegram_id) DO UPDATE SET username = COALESCE(excluded.username, users.username), first_name = COALESCE(excluded.first_name, users.first_name)
  `).run(telegramId, username || null, firstName || null);
}

export function getStats() {
  const d = getDb();
  return {
    total: (d.prepare('SELECT COUNT(*) as c FROM resources').get() as { c: number }).c,
    approved: (d.prepare("SELECT COUNT(*) as c FROM resources WHERE status = 'approved'").get() as { c: number }).c,
    pending: (d.prepare("SELECT COUNT(*) as c FROM resources WHERE status = 'pending'").get() as { c: number }).c,
    users: (d.prepare('SELECT COUNT(*) as c FROM users').get() as { c: number }).c,
  };
}

export function setAdmin(telegramId: number): boolean {
  getOrCreateUser(telegramId, undefined, undefined);
  return (getDb().prepare("UPDATE users SET role = 'admin' WHERE telegram_id = ?").run(telegramId).changes) > 0;
}
export function isAdmin(telegramId: number): boolean {
  const user = getDb().prepare("SELECT role FROM users WHERE telegram_id = ?").get(telegramId) as { role: string } | undefined;
  return user?.role === 'admin';
}
DBTS

# ---- 11. 创建 bot/index.ts ----
info "创建 Bot 模块..."
cat > src/bot/index.ts << 'BOTTs'
import { Bot, Context, session, SessionFlavor } from 'grammy';
import { getOrCreateUser, searchResources, addResource, approveResource, rejectResource, deleteResource, getPendingResources, getCategories, getResourcesByCategory, getStats, isAdmin, setAdmin, type Resource } from './database';

interface SessionData { step: 'idle' | 'waiting_title' | 'waiting_desc' | 'waiting_url' | 'waiting_category' | 'waiting_tags'; draft: { title?: string; description?: string; url?: string; category_id?: number; tags?: string[] }; }
type MyContext = Context & SessionFlavor<SessionData>;

const BOT_TOKEN = process.env.TELEGRAM_BOT_TOKEN || '';
const ADMIN_IDS = (process.env.ADMIN_TELEGRAM_IDS || '').split(',').map(id => parseInt(id.trim())).filter(Boolean);
let bot: Bot<MyContext> | null = null;

function getInitialSession(): SessionData { return { step: 'idle', draft: {} }; }
function formatResource(r: Resource): string {
  const lines: string[] = [];
  lines.push(`📌 *${escapeMd(r.title)}*`);
  if (r.description) lines.push(`📝 ${escapeMd(r.description)}`);
  if (r.url) lines.push(`🔗 ${r.url}`);
  if (r.category_name) lines.push(`📂 ${escapeMd(r.category_name)}`);
  if (r.tags && r.tags.length > 0) lines.push(`🏷️ ${r.tags.map(t => '#' + escapeMd(t)).join(' ')}`);
  return lines.join('\n');
}
function escapeMd(text: string): string { return text.replace(/([_*\[\]()~`>#+\-=|{}.!\\])/g, '\\$1'); }

export function createBot(): Bot<MyContext> {
  if (!BOT_TOKEN) throw new Error('TELEGRAM_BOT_TOKEN not set');
  bot = new Bot<MyContext>(BOT_TOKEN);
  bot.use(session({ initial: getInitialSession }));
  bot.use(async (ctx, next) => { const user = ctx.from; if (user) getOrCreateUser(user.id, user.username, user.first_name); await next(); });

  bot.command('start', async (ctx) => {
    await ctx.reply('🔍 *极搜索引 Bot*\n\n欢迎使用 Telegram 资源索引机器人！\n\n📖 *可用指令:*\n/search \\- 搜索资源\n/submit \\- 提交资源\n/categories \\- 浏览分类\n/pending \\- 待审核 \\(管理员\\)\n/stats \\- 统计信息\n/help \\- 帮助\n\n💡 直接发送关键词也可以搜索资源！', { parse_mode: 'MarkdownV2' });
  });

  bot.command('help', async (ctx) => {
    await ctx.reply('📖 *使用帮助*\n\n*搜索资源:*\n• /search 关键词\n• 或直接发送关键词\n\n*提交资源:*\n• /submit 开始提交流程\n\n*浏览分类:*\n• /categories 查看所有分类\n\n*管理员:*\n• /pending /approve ID /reject ID /delete ID', { parse_mode: 'MarkdownV2' });
  });

  bot.command('search', async (ctx) => {
    const query = ctx.match?.trim();
    if (!query) { await ctx.reply(' 请提供搜索关键词\n用法: /search 关键词'); return; }
    await ctx.reply('🔎 搜索中...');
    try {
      const results = searchResources(query);
      if (results.length === 0) { await ctx.reply(`😔 没有找到与 "${query}" 相关的资源`); return; }
      await ctx.reply(`✅ 找到 ${results.length} 个结果:`);
      for (const r of results) await ctx.reply(formatResource(r), { parse_mode: 'MarkdownV2' });
    } catch (error) { console.error('Search error:', error); await ctx.reply(' 搜索出错'); }
  });

  bot.command('categories', async (ctx) => {
    const categories = getCategories();
    if (categories.length === 0) { await ctx.reply('📂 暂无分类'); return; }
    const lines = ['📂 *资源分类*'];
    for (const c of categories) lines.push(`${c.icon || '📁'} *${escapeMd(c.name)}* \\- ${c.count} 个资源\n/cat_${c.id}`);
    await ctx.reply(lines.join('\n\n'), { parse_mode: 'MarkdownV2' });
  });

  bot.hears(/^\/cat_(\d+)$/, async (ctx) => {
    const resources = getResourcesByCategory(parseInt(ctx.match[1]));
    if (resources.length === 0) { await ctx.reply('📂 该分类暂无资源'); return; }
    await ctx.reply(`✅ 共 ${resources.length} 个资源:`);
    for (const r of resources) await ctx.reply(formatResource(r), { parse_mode: 'MarkdownV2' });
  });

  bot.command('submit', async (ctx) => {
    ctx.session.step = 'waiting_title'; ctx.session.draft = {};
    await ctx.reply('📝 *提交资源*\n\n请先发送资源标题:', { parse_mode: 'MarkdownV2' });
  });

  bot.command('pending', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) { await ctx.reply('⛔ 仅管理员可用'); return; }
    const pending = getPendingResources();
    if (pending.length === 0) { await ctx.reply('✅ 没有待审核的资源'); return; }
    await ctx.reply(`📋 待审核资源 (${pending.length} 个):`);
    for (const r of pending) await ctx.reply(`${formatResource(r)}\n\n🆔 ID: \`${r.id}\``, { parse_mode: 'MarkdownV2' });
  });

  bot.command('approve', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) { await ctx.reply('⛔ 仅管理员可用'); return; }
    const id = parseInt(ctx.match?.trim() || '');
    if (!id) { await ctx.reply('用法: /approve 资源ID'); return; }
    await ctx.reply(approveResource(id) ? `✅ 资源 #${id} 已通过` : `❌ 未找到资源 #${id}`);
  });

  bot.command('reject', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) { await ctx.reply('⛔ 仅管理员可用'); return; }
    const id = parseInt(ctx.match?.trim() || '');
    if (!id) { await ctx.reply('用法: /reject 资源ID'); return; }
    await ctx.reply(rejectResource(id) ? `✅ 资源 #${id} 已拒绝` : `❌ 未找到资源 #${id}`);
  });

  bot.command('delete', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) { await ctx.reply('⛔ 仅管理员可用'); return; }
    const id = parseInt(ctx.match?.trim() || '');
    if (!id) { await ctx.reply('用法: /delete 资源ID'); return; }
    await ctx.reply(deleteResource(id) ? `✅ 资源 #${id} 已删除` : `❌ 未找到资源 #${id}`);
  });

  bot.command('stats', async (ctx) => {
    const s = getStats();
    await ctx.reply(`📊 *统计信息*\n\n📦 总资源: ${s.total}\n✅ 已审核: ${s.approved}\n⏳ 待审核: ${s.pending}\n👥 用户: ${s.users}`, { parse_mode: 'MarkdownV2' });
  });

  bot.command('setadmin', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || !ADMIN_IDS.includes(userId)) { await ctx.reply('⛔ 无权限'); return; }
    const targetId = parseInt(ctx.match?.trim() || '');
    if (!targetId) { await ctx.reply('用法: /setadmin telegram_id'); return; }
    await ctx.reply(setAdmin(targetId) ? `✅ 用户 ${targetId} 已设为管理员` : '❌ 设置失败');
  });

  bot.on('message:text', async (ctx) => {
    const text = ctx.message.text;
    if (text.startsWith('/')) return;
    const step = ctx.session.step;
    if (step !== 'idle') { await handleSubmissionFlow(ctx, text); return; }
    const results = searchResources(text);
    if (results.length === 0) { await ctx.reply(`😔 没有找到与 "${text}" 相关的资源`); return; }
    await ctx.reply(`✅ 找到 ${results.length} 个结果:`);
    for (const r of results.slice(0, 5)) await ctx.reply(formatResource(r), { parse_mode: 'MarkdownV2' });
  });

  return bot;
}

async function handleSubmissionFlow(ctx: MyContext, text: string): Promise<void> {
  const step = ctx.session.step;
  const draft = ctx.session.draft;
  switch (step) {
    case 'waiting_title':
      draft.title = text; ctx.session.step = 'waiting_desc';
      await ctx.reply('📝 请发送资源描述（或 /skip 跳过）:'); break;
    case 'waiting_desc':
      draft.description = text === '/skip' ? undefined : text; ctx.session.step = 'waiting_url';
      await ctx.reply('🔗 请发送资源链接（或 /skip 跳过）:'); break;
    case 'waiting_url':
      draft.url = text === '/skip' ? undefined : text; ctx.session.step = 'waiting_category';
      const cats = getCategories();
      await ctx.reply('📂 请选择分类（发送数字）:\n\n' + cats.map(c => `${c.id}. ${c.icon} ${c.name}`).join('\n')); break;
    case 'waiting_category': {
      const catId = parseInt(text);
      if (isNaN(catId)) { await ctx.reply('⚠️ 请发送有效的分类数字'); return; }
      draft.category_id = catId; ctx.session.step = 'waiting_tags';
      await ctx.reply('🏷️ 请发送标签（空格分隔，如: 电影 4k 中文）\n或 /skip 跳过'); break;
    }
    case 'waiting_tags': {
      draft.tags = text === '/skip' ? [] : text.split(/\s+/).filter(Boolean);
      const userId = ctx.from?.id;
      if (!userId || !draft.title) { await ctx.reply('❌ 提交失败'); ctx.session.step = 'idle'; ctx.session.draft = {}; return; }
      try {
        const id = addResource(draft.title, draft.description || null, draft.url || null, draft.category_id || null, userId, draft.tags || []);
        await ctx.reply(`✅ *提交成功！*\n\n🆔 ID: \`${id}\`\n ${escapeMd(draft.title)}\n 等待审核`, { parse_mode: 'MarkdownV2' });
      } catch (e) { console.error(e); await ctx.reply('❌ 提交失败'); }
      ctx.session.step = 'idle'; ctx.session.draft = {}; break;
    }
  }
}

export function startBot(): void {
  if (!bot) createBot();
  bot!.start({ onStart: (info) => console.log(`✅ Telegram Bot started as @${info.username}`) });
}
BOTTs

# ---- 12. 创建 server.ts ----
info "创建 server.ts..."
cat > src/server.ts << 'SERVERTS'
import { createServer } from 'http';
import { parse } from 'url';
import next from 'next';
import { createBot } from './bot';

const dev = process.env.COZE_PROJECT_ENV !== 'PROD';
const hostname = '0.0.0.0';
const port = parseInt(process.env.PORT || '3000', 10);

const app = next({ dev, hostname, port });
const handle = app.getRequestHandler();

app.prepare().then(async () => {
  const botToken = process.env.TELEGRAM_BOT_TOKEN;
  if (botToken) {
    try {
      console.log('[Bot] Starting Telegram Bot...');
      const bot = createBot();
      bot.start({
        onStart: (info) => console.log(`✅ Telegram Bot started as @${info.username}`),
      }).catch((err) => console.error('[Bot] Error:', err));
    } catch (error) { console.error('[Bot] Failed to start:', error); }
  }

  const server = createServer(async (req, res) => {
    try { const parsedUrl = parse(req.url!, true); await handle(req, res, parsedUrl); }
    catch (err) { console.error('Error:', req.url, err); res.statusCode = 500; res.end('Internal server error'); }
  });
  server.listen(port, hostname, () => { console.log(`> Server listening at http://${hostname}:${port}`); });
});
SERVERTS

# ---- 13. 创建 API routes ----
info "创建 API 路由..."
cat > src/app/api/stats/route.ts << 'STATSAPI'
import { NextResponse } from 'next/server';
import { getStats } from '@/bot/database';
export function GET() { try { return NextResponse.json(getStats()); } catch { return NextResponse.json({ total: 0, approved: 0, pending: 0, users: 0 }); } }
STATSAPI

cat > src/app/api/categories/route.ts << 'CATAPI'
import { NextResponse } from 'next/server';
import { getCategories } from '@/bot/database';
export function GET() { try { return NextResponse.json(getCategories()); } catch { return NextResponse.json([]); } }
CATAPI

# ---- 14. 创建 layout.tsx ----
info "创建页面..."
cat > src/app/layout.tsx << 'LAYOUT'
import type { Metadata } from 'next';
import './globals.css';
export const metadata: Metadata = { title: { default: '极搜索引 Bot', template: '%s | 极搜索引' } };
export default function RootLayout({ children }: { children: React.ReactNode }) {
  return <html lang="zh-CN"><body className="antialiased">{children}</body></html>;
}
LAYOUT

# ---- 15. 创建 page.tsx ----
cat > src/app/page.tsx << 'PAGE'
'use client';
import { useEffect, useState } from 'react';
interface Stats { total: number; approved: number; pending: number; users: number; }
interface Category { id: number; name: string; description: string | null; icon: string | null; count: number; }
export default function Home() {
  const [stats, setStats] = useState<Stats | null>(null);
  const [categories, setCategories] = useState<Category[]>([]);
  const [loading, setLoading] = useState(true);
  useEffect(() => {
    async function fetchData() {
      try {
        const [s, c] = await Promise.all([fetch('/api/stats'), fetch('/api/categories')]);
        if (s.ok) setStats(await s.json());
        if (c.ok) setCategories(await c.json());
      } catch (err) { console.error(err); } finally { setLoading(false); }
    }
    fetchData();
  }, []);
  return (
    <div className="min-h-screen bg-gradient-to-br from-slate-900 via-blue-950 to-slate-900 text-white">
      <header className="border-b border-white/10"><div className="mx-auto max-w-5xl px-6 py-4 flex items-center justify-between">
        <div className="flex items-center gap-3"><div className="w-10 h-10 rounded-xl bg-gradient-to-br from-blue-500 to-cyan-400 flex items-center justify-center text-xl">🔍</div>
        <div><h1 className="text-lg font-bold">极搜索引 Bot</h1><p className="text-xs text-slate-400">Telegram 资源搜索引擎</p></div></div>
        <a href="https://t.me/jisou_index_bot" target="_blank" className="px-4 py-2 rounded-lg bg-blue-600 hover:bg-blue-500 text-sm font-medium">打开 Bot</a>
      </div></header>
      <section className="mx-auto max-w-5xl px-6 py-16 text-center">
        <h2 className="text-4xl sm:text-5xl font-bold mb-4 bg-gradient-to-r from-white to-blue-200 bg-clip-text text-transparent">Telegram 资源索引</h2>
        <p className="text-slate-400 text-lg mb-8">精准搜索群组、频道、视频、音乐等各类资源</p>
      </section>
      <section className="mx-auto max-w-5xl px-6 pb-12">
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-4">
          {[{label:'总资源',value:loading?'-':stats?.total??0,icon:'📦'},{label:'已收录',value:loading?'-':stats?.approved??0,icon:'✅'},{label:'待审核',value:loading?'-':stats?.pending??0,icon:'⏳'},{label:'用户数',value:loading?'-':stats?.users??0,icon:'👥'}].map((s,i)=>(
            <div key={i} className="p-4 rounded-xl bg-white/5 border border-white/10"><div className="text-2xl mb-1">{s.icon}</div><div className="text-2xl font-bold">{s.value}</div><div className="text-sm text-slate-400">{s.label}</div></div>
          ))}
        </div>
      </section>
      <section className="mx-auto max-w-5xl px-6 pb-16">
        <h3 className="text-2xl font-bold mb-6 text-center">资源分类</h3>
        <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-4 gap-4">
          {categories.map((c)=>(<div key={c.id} className="p-4 rounded-xl bg-white/5 border border-white/10"><div className="text-2xl mb-2">{c.icon||'📁'}</div><div className="font-medium">{c.name}</div><div className="text-sm text-slate-400">{c.count} 个资源</div></div>))}
        </div>
      </section>
      <footer className="border-t border-white/10 py-8 text-center text-sm text-slate-500"><p>极搜索引 Bot</p></footer>
    </div>
  );
}
PAGE

# ---- 16. 创建 globals.css ----
cat > src/app/globals.css << 'CSS'
@import "tailwindcss";
CSS

# ---- 17. 安装依赖 ----
info "安装项目依赖..."
pnpm install

# ---- 18. 构建项目 ----
info "构建项目..."
pnpm next build
pnpm tsup src/server.ts --format cjs --platform node --target node20 --outDir dist --no-splitting --no-minify

# ---- 19. 创建 PM2 配置 ----
info "配置 PM2..."
cat > ecosystem.config.js << EOF
module.exports = {
  apps: [{
    name: 'tg-index-bot',
    script: 'dist/server.js',
    cwd: '${APP_DIR}',
    instances: 1,
    autorestart: true,
    watch: false,
    max_memory_restart: '500M',
    env: { NODE_ENV: 'production', PORT: 3000 }
  }]
}
EOF

# ---- 20. 启动服务 ----
info "启动服务..."
pm2 delete tg-index-bot 2>/dev/null || true
pm2 start ecosystem.config.js
pm2 save
pm2 startup -y 2>/dev/null || true

# ---- 21. 防火墙 ----
info "开放端口..."
ufw allow 3000/tcp 2>/dev/null || warn "ufw 未启用"

# ---- 完成 ----
echo ""
echo "=========================================="
echo -e "  ${GREEN}部署完成!${NC}"
echo "=========================================="
echo ""
echo "  Web 面板:  http://$(curl -s ifconfig.me 2>/dev/null || echo 'YOUR_IP'):3000"
echo "  Bot Token: ${BOT_TOKEN:0:10}..."
echo ""
echo "  常用命令:"
echo "    pm2 status              # 查看状态"
echo "    pm2 logs tg-index-bot   # 查看日志"
echo "    pm2 restart tg-index-bot  # 重启"
echo "=========================================="
