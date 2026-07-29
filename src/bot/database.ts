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
    if (!fs.existsSync(dir)) {
      fs.mkdirSync(dir, { recursive: true });
    }
    db = new Database(DB_PATH);
    db.pragma('journal_mode = WAL');
    db.pragma('foreign_keys = ON');
    initTables(db);
  }
  return db;
}

function initTables(db: Database.Database): void {
  // Users table
  db.exec(`
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY,
      telegram_id INTEGER UNIQUE NOT NULL,
      username TEXT,
      first_name TEXT,
      role TEXT DEFAULT 'user' CHECK(role IN ('user', 'contributor', 'admin')),
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP
    )
  `);

  // Categories table
  db.exec(`
    CREATE TABLE IF NOT EXISTS categories (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT UNIQUE NOT NULL,
      description TEXT,
      icon TEXT,
      sort_order INTEGER DEFAULT 0
    )
  `);

  // Resources table
  db.exec(`
    CREATE TABLE IF NOT EXISTS resources (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      description TEXT,
      url TEXT,
      category_id INTEGER,
      submitted_by INTEGER NOT NULL,
      status TEXT DEFAULT 'pending' CHECK(status IN ('pending', 'approved', 'rejected')),
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
      updated_at DATETIME DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (category_id) REFERENCES categories(id),
      FOREIGN KEY (submitted_by) REFERENCES users(telegram_id)
    )
  `);

  // Tags table
  db.exec(`
    CREATE TABLE IF NOT EXISTS tags (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT UNIQUE NOT NULL
    )
  `);

  // Resource-Tags relation
  db.exec(`
    CREATE TABLE IF NOT EXISTS resource_tags (
      resource_id INTEGER NOT NULL,
      tag_id INTEGER NOT NULL,
      PRIMARY KEY (resource_id, tag_id),
      FOREIGN KEY (resource_id) REFERENCES resources(id) ON DELETE CASCADE,
      FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE
    )
  `);

  // Full-text search index
  db.exec(`
    CREATE VIRTUAL TABLE IF NOT EXISTS resources_fts USING fts5(
      title,
      description,
      tags,
      content='resources',
      content_rowid='id'
    )
  `);

  // Triggers to keep FTS in sync
  db.exec(`
    CREATE TRIGGER IF NOT EXISTS resources_ai AFTER INSERT ON resources BEGIN
      INSERT INTO resources_fts(rowid, title, description, tags)
      VALUES (
        new.id,
        new.title,
        new.description,
        (SELECT GROUP_CONCAT(t.name, ' ') FROM tags t
         JOIN resource_tags rt ON t.id = rt.tag_id
         WHERE rt.resource_id = new.id)
      );
    END
  `);

  db.exec(`
    CREATE TRIGGER IF NOT EXISTS resources_ad AFTER DELETE ON resources BEGIN
      DELETE FROM resources_fts WHERE rowid = old.id;
    END
  `);

  db.exec(`
    CREATE TRIGGER IF NOT EXISTS resources_au AFTER UPDATE ON resources BEGIN
      DELETE FROM resources_fts WHERE rowid = old.id;
      INSERT INTO resources_fts(rowid, title, description, tags)
      VALUES (
        new.id,
        new.title,
        new.description,
        (SELECT GROUP_CONCAT(t.name, ' ') FROM tags t
         JOIN resource_tags rt ON t.id = rt.tag_id
         WHERE rt.resource_id = new.id)
      );
    END
  `);

  // Seed default categories
  const count = db.prepare('SELECT COUNT(*) as c FROM categories').get() as { c: number };
  if (count.c === 0) {
    const insert = db.prepare('INSERT INTO categories (name, description, icon, sort_order) VALUES (?, ?, ?, ?)');
    const defaults: [string, string, string, number][] = [
      ['群组', 'Telegram 群组资源', '👥', 1],
      ['频道', 'Telegram 频道资源', '📢', 2],
      ['视频', '视频资源', '🎬', 3],
      ['音乐', '音乐资源', '🎵', 4],
      ['工具', '工具与软件', '🔧', 5],
      ['学习', '学习资料', '📚', 6],
      ['其他', '其他资源', '📦', 7],
    ];
    const insertMany = db.transaction((items: [string, string, string, number][]) => {
      for (const item of items) {
        insert.run(...item);
      }
    });
    insertMany(defaults);
  }
}

// ============ Query Helpers ============

export interface Resource {
  id: number;
  title: string;
  description: string | null;
  url: string | null;
  category_id: number | null;
  submitted_by: number;
  status: 'pending' | 'approved' | 'rejected';
  created_at: string;
  updated_at: string;
  category_name?: string;
  tags?: string[];
  submitter_name?: string;
}

export function searchResources(query: string, limit = 10): Resource[] {
  const d = getDb();
  type RawRow = Omit<Resource, 'tags'> & { tags: string | null };
  const rows = d.prepare(`
    SELECT r.*, c.name as category_name,
      (SELECT GROUP_CONCAT(t.name, ',') FROM tags t
       JOIN resource_tags rt ON t.id = rt.tag_id
       WHERE rt.resource_id = r.id) as tags,
      (SELECT u.username || ' (@' || u.username || ')' FROM users u WHERE u.telegram_id = r.submitted_by) as submitter_name
    FROM resources r
    LEFT JOIN categories c ON r.category_id = c.id
    WHERE r.id IN (
      SELECT rowid FROM resources_fts
      WHERE resources_fts MATCH ?
    ) AND r.status = 'approved'
    ORDER BY r.created_at DESC
    LIMIT ?
  `).all(query + '*', limit) as RawRow[];

  return rows.map(r => ({
    ...r,
    tags: r.tags ? r.tags.split(',') : [],
  }));
}

export function addResource(
  title: string,
  description: string | null,
  url: string | null,
  categoryId: number | null,
  submittedBy: number,
  tagNames: string[] = []
): number {
  const d = getDb();

  const insertResource = d.prepare(`
    INSERT INTO resources (title, description, url, category_id, submitted_by)
    VALUES (?, ?, ?, ?, ?)
  `);

  const result = insertResource.run(title, description, url, categoryId, submittedBy);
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

    // Update FTS with tags
    d.prepare(`
      DELETE FROM resources_fts WHERE rowid = ?
    `).run(resourceId);
    d.prepare(`
      INSERT INTO resources_fts(rowid, title, description, tags)
      VALUES (?, ?, ?, ?)
    `).run(
      resourceId,
      title,
      description || '',
      tagNames.join(' ')
    );
  }

  return resourceId;
}

export function approveResource(id: number): boolean {
  const d = getDb();
  const result = d.prepare("UPDATE resources SET status = 'approved', updated_at = CURRENT_TIMESTAMP WHERE id = ?").run(id);
  return result.changes > 0;
}

export function rejectResource(id: number): boolean {
  const d = getDb();
  const result = d.prepare("UPDATE resources SET status = 'rejected', updated_at = CURRENT_TIMESTAMP WHERE id = ?").run(id);
  return result.changes > 0;
}

export function deleteResource(id: number): boolean {
  const d = getDb();
  const result = d.prepare('DELETE FROM resources WHERE id = ?').run(id);
  return result.changes > 0;
}

export function getPendingResources(limit = 10): Resource[] {
  const d = getDb();
  type RawRow = Omit<Resource, 'tags'> & { tags: string | null };
  const rows = d.prepare(`
    SELECT r.*, c.name as category_name,
      (SELECT GROUP_CONCAT(t.name, ',') FROM tags t
       JOIN resource_tags rt ON t.id = rt.tag_id
       WHERE rt.resource_id = r.id) as tags,
      (SELECT u.username FROM users u WHERE u.telegram_id = r.submitted_by) as submitter_name
    FROM resources r
    LEFT JOIN categories c ON r.category_id = c.id
    WHERE r.status = 'pending'
    ORDER BY r.created_at ASC
    LIMIT ?
  `).all(limit) as RawRow[];

  return rows.map(r => ({
    ...r,
    tags: r.tags ? r.tags.split(',') : [],
  }));
}

export function getCategories(): { id: number; name: string; description: string | null; icon: string | null; count: number }[] {
  const d = getDb();
  return d.prepare(`
    SELECT c.id, c.name, c.description, c.icon,
      (SELECT COUNT(*) FROM resources r WHERE r.category_id = c.id AND r.status = 'approved') as count
    FROM categories c
    ORDER BY c.sort_order ASC
  `).all() as { id: number; name: string; description: string | null; icon: string | null; count: number }[];
}

export function getResourcesByCategory(categoryId: number, limit = 10): Resource[] {
  const d = getDb();
  type RawRow = Omit<Resource, 'tags'> & { tags: string | null };
  const rows = d.prepare(`
    SELECT r.*, c.name as category_name,
      (SELECT GROUP_CONCAT(t.name, ',') FROM tags t
       JOIN resource_tags rt ON t.id = rt.tag_id
       WHERE rt.resource_id = r.id) as tags
    FROM resources r
    LEFT JOIN categories c ON r.category_id = c.id
    WHERE r.category_id = ? AND r.status = 'approved'
    ORDER BY r.created_at DESC
    LIMIT ?
  `).all(categoryId, limit) as RawRow[];

  return rows.map(r => ({
    ...r,
    tags: r.tags ? r.tags.split(',') : [],
  }));
}

export function getOrCreateUser(telegramId: number, username: string | undefined, firstName: string | undefined): void {
  const d = getDb();
  d.prepare(`
    INSERT INTO users (telegram_id, username, first_name)
    VALUES (?, ?, ?)
    ON CONFLICT(telegram_id) DO UPDATE SET
      username = COALESCE(excluded.username, users.username),
      first_name = COALESCE(excluded.first_name, users.first_name)
  `).run(telegramId, username || null, firstName || null);
}

export function getStats(): { total: number; approved: number; pending: number; users: number } {
  const d = getDb();
  const total = (d.prepare('SELECT COUNT(*) as c FROM resources').get() as { c: number }).c;
  const approved = (d.prepare("SELECT COUNT(*) as c FROM resources WHERE status = 'approved'").get() as { c: number }).c;
  const pending = (d.prepare("SELECT COUNT(*) as c FROM resources WHERE status = 'pending'").get() as { c: number }).c;
  const users = (d.prepare('SELECT COUNT(*) as c FROM users').get() as { c: number }).c;
  return { total, approved, pending, users };
}

export function setAdmin(telegramId: number): boolean {
  const d = getDb();
  getOrCreateUser(telegramId, undefined, undefined);
  const result = d.prepare("UPDATE users SET role = 'admin' WHERE telegram_id = ?").run(telegramId);
  return result.changes > 0;
}

export function isAdmin(telegramId: number): boolean {
  const d = getDb();
  const user = d.prepare("SELECT role FROM users WHERE telegram_id = ?").get(telegramId) as { role: string } | undefined;
  return user?.role === 'admin';
}
