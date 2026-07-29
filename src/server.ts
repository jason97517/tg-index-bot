import { createServer } from 'http';
import { parse } from 'url';
import next from 'next';
import { createBot } from './bot';

const dev = process.env.COZE_PROJECT_ENV !== 'PROD';
const hostname = process.env.HOSTNAME || 'localhost';
const port = parseInt(process.env.PORT || '5000', 10);

// Create Next.js app
const app = next({ dev, hostname, port });
const handle = app.getRequestHandler();

app.prepare().then(async () => {
  // Start Telegram Bot
  const botToken = process.env.TELEGRAM_BOT_TOKEN;
  console.log(`[Bot] TELEGRAM_BOT_TOKEN present: ${!!botToken}, length: ${botToken?.length || 0}`);
  if (botToken) {
    try {
      console.log('[Bot] Creating bot instance...');
      const bot = createBot();
      console.log('[Bot] Starting bot...');
      bot.start({
        onStart: (info) => {
          console.log(`✅ Telegram Bot started as @${info.username}`);
        },
      }).then(() => {
        console.log('[Bot] bot.start() resolved');
      }).catch((err) => {
        console.error('[Bot] bot.start() rejected:', err);
      });
    } catch (error) {
      console.error('[Bot] Failed to start Telegram Bot:', error);
    }
  } else {
    console.log('⚠️ TELEGRAM_BOT_TOKEN not set, Bot will not start');
  }

  const server = createServer(async (req, res) => {
    try {
      const parsedUrl = parse(req.url!, true);
      await handle(req, res, parsedUrl);
    } catch (err) {
      console.error('Error occurred handling', req.url, err);
      res.statusCode = 500;
      res.end('Internal server error');
    }
  });
  server.once('error', err => {
    console.error(err);
    process.exit(1);
  });
  server.listen(port, () => {
    console.log(
      `> Server listening at http://${hostname}:${port} as ${
        dev ? 'development' : process.env.COZE_PROJECT_ENV
      }`,
    );
  });
});
