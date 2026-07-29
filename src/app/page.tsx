'use client';

import { useEffect, useState } from 'react';

interface Stats {
  total: number;
  approved: number;
  pending: number;
  users: number;
}

interface Category {
  id: number;
  name: string;
  description: string | null;
  icon: string | null;
  count: number;
}

export default function Home() {
  const [stats, setStats] = useState<Stats | null>(null);
  const [categories, setCategories] = useState<Category[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    async function fetchData() {
      try {
        const [statsRes, catRes] = await Promise.all([
          fetch('/api/stats'),
          fetch('/api/categories'),
        ]);
        if (statsRes.ok) setStats(await statsRes.json());
        if (catRes.ok) setCategories(await catRes.json());
      } catch (err) {
        console.error('Failed to fetch data:', err);
      } finally {
        setLoading(false);
      }
    }
    fetchData();
  }, []);

  return (
    <div className="min-h-screen bg-gradient-to-br from-slate-900 via-blue-950 to-slate-900 text-white">
      {/* Header */}
      <header className="border-b border-white/10 backdrop-blur-sm">
        <div className="mx-auto max-w-5xl px-6 py-4 flex items-center justify-between">
          <div className="flex items-center gap-3">
            <div className="w-10 h-10 rounded-xl bg-gradient-to-br from-blue-500 to-cyan-400 flex items-center justify-center text-xl font-bold">
              🔍
            </div>
            <div>
              <h1 className="text-lg font-bold">极搜索引 Bot</h1>
              <p className="text-xs text-slate-400">Telegram 资源搜索引擎</p>
            </div>
          </div>
          <a
            href="https://t.me/jisou_index_bot"
            target="_blank"
            rel="noopener noreferrer"
            className="px-4 py-2 rounded-lg bg-blue-600 hover:bg-blue-500 transition-colors text-sm font-medium"
          >
            打开 Bot
          </a>
        </div>
      </header>

      {/* Hero */}
      <section className="mx-auto max-w-5xl px-6 py-16 text-center">
        <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-blue-500/20 border border-blue-500/30 text-blue-300 text-xs mb-6">
          <span className="w-2 h-2 rounded-full bg-green-400 animate-pulse" />
          Bot 运行中
        </div>
        <h2 className="text-4xl sm:text-5xl font-bold mb-4 bg-gradient-to-r from-white to-blue-200 bg-clip-text text-transparent">
          Telegram 资源索引
        </h2>
        <p className="text-slate-400 text-lg max-w-2xl mx-auto mb-8">
          精准搜索群组、频道、视频、音乐等各类资源。
          <br />
          在 Telegram 中发送关键词即可搜索。
        </p>
        <div className="flex flex-wrap justify-center gap-4">
          <a
            href="https://t.me/jisou_index_bot"
            target="_blank"
            rel="noopener noreferrer"
            className="px-6 py-3 rounded-xl bg-gradient-to-r from-blue-600 to-cyan-500 hover:from-blue-500 hover:to-cyan-400 transition-all font-medium shadow-lg shadow-blue-500/25"
          >
            开始使用
          </a>
          <a
            href="#features"
            className="px-6 py-3 rounded-xl border border-white/20 hover:bg-white/5 transition-colors font-medium"
          >
            了解更多
          </a>
        </div>
      </section>

      {/* Stats */}
      <section className="mx-auto max-w-5xl px-6 pb-12">
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-4">
          <StatCard
            label="总资源"
            value={loading ? '-' : stats?.total ?? 0}
            icon="📦"
          />
          <StatCard
            label="已收录"
            value={loading ? '-' : stats?.approved ?? 0}
            icon="✅"
          />
          <StatCard
            label="待审核"
            value={loading ? '-' : stats?.pending ?? 0}
            icon="⏳"
          />
          <StatCard
            label="用户数"
            value={loading ? '-' : stats?.users ?? 0}
            icon="👥"
          />
        </div>
      </section>

      {/* Categories */}
      <section id="features" className="mx-auto max-w-5xl px-6 pb-16">
        <h3 className="text-2xl font-bold mb-6 text-center">资源分类</h3>
        <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-4 gap-4">
          {categories.map((cat) => (
            <div
              key={cat.id}
              className="p-4 rounded-xl bg-white/5 border border-white/10 hover:border-blue-500/50 transition-colors"
            >
              <div className="text-2xl mb-2">{cat.icon || '📁'}</div>
              <div className="font-medium">{cat.name}</div>
              <div className="text-sm text-slate-400">{cat.count} 个资源</div>
            </div>
          ))}
          {categories.length === 0 && !loading && (
            <div className="col-span-full text-center text-slate-500 py-8">
              暂无分类数据
            </div>
          )}
        </div>
      </section>

      {/* Commands */}
      <section className="mx-auto max-w-5xl px-6 pb-16">
        <h3 className="text-2xl font-bold mb-6 text-center">Bot 指令</h3>
        <div className="grid sm:grid-cols-2 gap-4">
          <CommandCard cmd="/search 关键词" desc="搜索资源" />
          <CommandCard cmd="/submit" desc="提交新资源" />
          <CommandCard cmd="/categories" desc="浏览资源分类" />
          <CommandCard cmd="/help" desc="查看帮助" />
        </div>
      </section>

      {/* Footer */}
      <footer className="border-t border-white/10 py-8 text-center text-sm text-slate-500">
        <p>极搜索引 Bot - Telegram 资源搜索引擎</p>
      </footer>
    </div>
  );
}

function StatCard({ label, value, icon }: { label: string; value: number | string; icon: string }) {
  return (
    <div className="p-4 rounded-xl bg-white/5 border border-white/10 backdrop-blur-sm">
      <div className="text-2xl mb-1">{icon}</div>
      <div className="text-2xl font-bold">{value}</div>
      <div className="text-sm text-slate-400">{label}</div>
    </div>
  );
}

function CommandCard({ cmd, desc }: { cmd: string; desc: string }) {
  return (
    <div className="flex items-center gap-4 p-4 rounded-xl bg-white/5 border border-white/10">
      <code className="px-3 py-1 rounded-lg bg-blue-500/20 text-blue-300 text-sm font-mono">
        {cmd}
      </code>
      <span className="text-slate-300">{desc}</span>
    </div>
  );
}
