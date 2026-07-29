import { Bot, Context, session, SessionFlavor } from 'grammy';
import {
  getDb,
  getOrCreateUser,
  searchResources,
  addResource,
  approveResource,
  rejectResource,
  deleteResource,
  getPendingResources,
  getCategories,
  getResourcesByCategory,
  getStats,
  isAdmin,
  setAdmin,
  type Resource,
} from './database';

interface SessionData {
  step: 'idle' | 'waiting_title' | 'waiting_desc' | 'waiting_url' | 'waiting_category' | 'waiting_tags';
  draft: {
    title?: string;
    description?: string;
    url?: string;
    category_id?: number;
    tags?: string[];
  };
}

type MyContext = Context & SessionFlavor<SessionData>;

const BOT_TOKEN = process.env.TELEGRAM_BOT_TOKEN || '';
const ADMIN_IDS = (process.env.ADMIN_TELEGRAM_IDS || '').split(',').map(id => parseInt(id.trim())).filter(Boolean);

let bot: Bot<MyContext> | null = null;

function getInitialSession(): SessionData {
  return {
    step: 'idle',
    draft: {},
  };
}

function formatResource(r: Resource): string {
  const lines: string[] = [];
  lines.push(`📌 *${escapeMd(r.title)}*`);
  if (r.description) lines.push(`📝 ${escapeMd(r.description)}`);
  if (r.url) lines.push(`🔗 ${r.url}`);
  if (r.category_name) lines.push(`📂 ${escapeMd(r.category_name)}`);
  if (r.tags && r.tags.length > 0) lines.push(`🏷️ ${r.tags.map(t => `#${escapeMd(t)}`).join(' ')}`);
  return lines.join('\n');
}

function escapeMd(text: string): string {
  return text.replace(/([_*\[\]()~`>#+\-=|{}.!\\])/g, '\\$1');
}

export function createBot(): Bot<MyContext> {
  if (!BOT_TOKEN) {
    throw new Error('TELEGRAM_BOT_TOKEN environment variable is not set');
  }

  bot = new Bot<MyContext>(BOT_TOKEN);

  // Session middleware
  bot.use(session({ initial: getInitialSession }));

  // Auto-register user on every message
  bot.use(async (ctx, next) => {
    const user = ctx.from;
    if (user) {
      getOrCreateUser(user.id, user.username, user.first_name);
    }
    await next();
  });

  // ============ Commands ============

  // /start
  bot.command('start', async (ctx) => {
    const welcome = `
🔍 *极搜索引 Bot*

欢迎使用 Telegram 资源索引机器人！

📖 *可用指令:*
/search \\- 搜索资源
/submit \\- 提交资源
/categories \\- 浏览分类
/pending \\- 待审核资源 \\(管理员\\)
/stats \\- 统计信息
/help \\- 帮助

💡 直接发送关键词也可以搜索资源！
    `.trim();

    await ctx.reply(welcome, { parse_mode: 'MarkdownV2' });
  });

  // /help
  bot.command('help', async (ctx) => {
    const help = `
📖 *使用帮助*

*搜索资源:*
• /search 关键词
• 或直接发送关键词

*提交资源:*
• /submit 开始提交流程
• 按提示填写标题、描述、链接、分类、标签

*浏览分类:*
• /categories 查看所有分类

*管理员指令:*
• /pending \\- 查看待审核
• /approve 资源ID \\- 通过审核
• /reject 资源ID \\- 拒绝
• /delete 资源ID \\- 删除
• /stats \\- 统计信息
    `.trim();

    await ctx.reply(help, { parse_mode: 'MarkdownV2' });
  });

  // /search <query>
  bot.command('search', async (ctx) => {
    const query = ctx.match?.trim();
    if (!query) {
      await ctx.reply('🔍 请提供搜索关键词\n\n用法: /search 关键词');
      return;
    }

    await ctx.reply('🔎 搜索中...');

    try {
      const results = searchResources(query);
      if (results.length === 0) {
        await ctx.reply(`😔 没有找到与 "${query}" 相关的资源\n\n💡 试试其他关键词，或用 /submit 提交一个`);
        return;
      }

      await ctx.reply(`✅ 找到 ${results.length} 个结果:`);
      for (const r of results) {
        await ctx.reply(formatResource(r), { parse_mode: 'MarkdownV2' });
      }
    } catch (error) {
      console.error('Search error:', error);
      await ctx.reply('❌ 搜索出错，请稍后重试');
    }
  });

  // /categories
  bot.command('categories', async (ctx) => {
    const categories = getCategories();
    if (categories.length === 0) {
      await ctx.reply('📂 暂无分类');
      return;
    }

    const lines = ['📂 *资源分类*\n'];
    for (const c of categories) {
      lines.push(`${c.icon || '📁'} *${escapeMd(c.name)}* \\- ${c.count} 个资源`);
      lines.push(`/cat_${c.id}`);
    }

    await ctx.reply(lines.join('\n'), { parse_mode: 'MarkdownV2' });
  });

  // /cat_<id> - browse category
  bot.hears(/^\/cat_(\d+)$/, async (ctx) => {
    const categoryId = parseInt(ctx.match[1]);
    const resources = getResourcesByCategory(categoryId);

    if (resources.length === 0) {
      await ctx.reply('📂 该分类暂无资源');
      return;
    }

    await ctx.reply(`✅ 该分类下共 ${resources.length} 个资源:`);
    for (const r of resources) {
      await ctx.reply(formatResource(r), { parse_mode: 'MarkdownV2' });
    }
  });

  // /submit - start submission flow
  bot.command('submit', async (ctx) => {
    ctx.session.step = 'waiting_title';
    ctx.session.draft = {};
    await ctx.reply('📝 *提交资源*\n\n请先发送资源标题:', { parse_mode: 'MarkdownV2' });
  });

  // /pending - admin only
  bot.command('pending', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) {
      await ctx.reply('⛔ 仅管理员可用');
      return;
    }

    const pending = getPendingResources();
    if (pending.length === 0) {
      await ctx.reply('✅ 没有待审核的资源');
      return;
    }

    await ctx.reply(`📋 待审核资源 (${pending.length} 个):`);
    for (const r of pending) {
      const text = `${formatResource(r)}\n\n🆔 ID: \`${r.id}\`\n👤 提交者: ${r.submitter_name || '未知'}`;
      await ctx.reply(text, { parse_mode: 'MarkdownV2' });
    }
  });

  // /approve <id>
  bot.command('approve', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) {
      await ctx.reply('⛔ 仅管理员可用');
      return;
    }

    const id = parseInt(ctx.match?.trim() || '');
    if (!id) {
      await ctx.reply('用法: /approve 资源ID');
      return;
    }

    if (approveResource(id)) {
      await ctx.reply(`✅ 资源 #${id} 已通过审核`);
    } else {
      await ctx.reply(`❌ 未找到资源 #${id}`);
    }
  });

  // /reject <id>
  bot.command('reject', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) {
      await ctx.reply('⛔ 仅管理员可用');
      return;
    }

    const id = parseInt(ctx.match?.trim() || '');
    if (!id) {
      await ctx.reply('用法: /reject 资源ID');
      return;
    }

    if (rejectResource(id)) {
      await ctx.reply(`✅ 资源 #${id} 已拒绝`);
    } else {
      await ctx.reply(`❌ 未找到资源 #${id}`);
    }
  });

  // /delete <id>
  bot.command('delete', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || (!isAdmin(userId) && !ADMIN_IDS.includes(userId))) {
      await ctx.reply('⛔ 仅管理员可用');
      return;
    }

    const id = parseInt(ctx.match?.trim() || '');
    if (!id) {
      await ctx.reply('用法: /delete 资源ID');
      return;
    }

    if (deleteResource(id)) {
      await ctx.reply(`✅ 资源 #${id} 已删除`);
    } else {
      await ctx.reply(`❌ 未找到资源 #${id}`);
    }
  });

  // /stats
  bot.command('stats', async (ctx) => {
    const stats = getStats();
    const text = `
📊 *统计信息*

📦 总资源数: ${stats.total}
✅ 已审核: ${stats.approved}
⏳ 待审核: ${stats.pending}
👥 用户数: ${stats.users}
    `.trim();

    await ctx.reply(text, { parse_mode: 'MarkdownV2' });
  });

  // /setadmin <telegram_id> - only for initial admin setup
  bot.command('setadmin', async (ctx) => {
    const userId = ctx.from?.id;
    if (!userId || !ADMIN_IDS.includes(userId)) {
      await ctx.reply('⛔ 无权限');
      return;
    }

    const targetId = parseInt(ctx.match?.trim() || '');
    if (!targetId) {
      await ctx.reply('用法: /setadmin telegram_id');
      return;
    }

    if (setAdmin(targetId)) {
      await ctx.reply(`✅ 用户 ${targetId} 已设为管理员`);
    } else {
      await ctx.reply('❌ 设置失败');
    }
  });

  // ============ Submission Flow ============

  bot.on('message:text', async (ctx) => {
    const text = ctx.message.text;

    // Skip commands
    if (text.startsWith('/')) return;

    // Handle submission flow
    const step = ctx.session.step;
    if (step !== 'idle') {
      await handleSubmissionFlow(ctx, text);
      return;
    }

    // Default: treat as search query
    const results = searchResources(text);
    if (results.length === 0) {
      await ctx.reply(`😔 没有找到与 "${text}" 相关的资源\n\n💡 用 /submit 提交一个，或换个关键词试试`);
      return;
    }

    await ctx.reply(`✅ 找到 ${results.length} 个结果:`);
    for (const r of results.slice(0, 5)) {
      await ctx.reply(formatResource(r), { parse_mode: 'MarkdownV2' });
    }
  });

  return bot;
}

async function handleSubmissionFlow(ctx: MyContext, text: string): Promise<void> {
  const step = ctx.session.step;
  const draft = ctx.session.draft;

  switch (step) {
    case 'waiting_title':
      draft.title = text;
      ctx.session.step = 'waiting_desc';
      await ctx.reply('📝 请发送资源描述（或发送 /skip 跳过）:');
      break;

    case 'waiting_desc':
      if (text === '/skip') {
        draft.description = undefined;
      } else {
        draft.description = text;
      }
      ctx.session.step = 'waiting_url';
      await ctx.reply('🔗 请发送资源链接（或发送 /skip 跳过）:');
      break;

    case 'waiting_url':
      if (text === '/skip') {
        draft.url = undefined;
      } else {
        draft.url = text;
      }
      ctx.session.step = 'waiting_category';
      const categories = getCategories();
      const catList = categories.map(c => `${c.id}\\. ${c.icon} ${escapeMd(c.name)}`).join('\n');
      await ctx.reply(`📂 请选择分类（发送数字）:\n\n${catList}`, { parse_mode: 'MarkdownV2' });
      break;

    case 'waiting_category': {
      const catId = parseInt(text);
      if (isNaN(catId)) {
        await ctx.reply('⚠️ 请发送有效的分类数字');
        return;
      }
      draft.category_id = catId;
      ctx.session.step = 'waiting_tags';
      await ctx.reply('🏷️ 请发送标签（用空格分隔，如: 电影 4k 中文）\n或发送 /skip 跳过');
      break;
    }

    case 'waiting_tags': {
      if (text === '/skip') {
        draft.tags = [];
      } else {
        draft.tags = text.split(/\s+/).filter(Boolean);
      }

      // Save resource
      const userId = ctx.from?.id;
      if (!userId || !draft.title) {
        await ctx.reply('❌ 提交失败，请重新开始 /submit');
        ctx.session.step = 'idle';
        ctx.session.draft = {};
        return;
      }

      try {
        const resourceId = addResource(
          draft.title,
          draft.description || null,
          draft.url || null,
          draft.category_id || null,
          userId,
          draft.tags || []
        );

        await ctx.reply(
          `✅ *提交成功！*\n\n` +
          `🆔 资源ID: \`${resourceId}\`\n` +
          `📌 标题: ${escapeMd(draft.title)}\n` +
          `⏳ 状态: 等待管理员审核\n\n` +
          `感谢你的贡献！`,
          { parse_mode: 'MarkdownV2' }
        );
      } catch (error) {
        console.error('Submit error:', error);
        await ctx.reply('❌ 提交失败，请稍后重试');
      }

      // Reset session
      ctx.session.step = 'idle';
      ctx.session.draft = {};
      break;
    }
  }
}

export function startBot(): void {
  if (!bot) {
    createBot();
  }
  bot!.start({
    onStart: (info) => {
      console.log(`✅ Telegram Bot started as @${info.username}`);
    },
  });
}

export function stopBot(): void {
  if (bot) {
    bot.stop();
    bot = null;
  }
}
