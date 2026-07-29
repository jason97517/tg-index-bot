import type { Metadata } from 'next';
import './globals.css';

export const metadata: Metadata = {
  title: {
    default: '极搜索引 Bot - Telegram 资源搜索引擎',
    template: '%s | 极搜索引',
  },
  description: 'Telegram 资源索引机器人，帮你精准找到群组、频道、视频、音乐等各类资源',
  keywords: [
    'Telegram',
    '电报',
    '搜索引擎',
    '资源索引',
    '群组搜索',
    '频道搜索',
    'Bot',
  ],
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="zh-CN">
      <body className="antialiased">
        {children}
      </body>
    </html>
  );
}
