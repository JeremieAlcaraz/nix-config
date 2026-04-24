import Database from "better-sqlite3";
import path from "path";
import { fileURLToPath } from "url";
import type { PromptImage, RefImage } from "../src/types/prompt-image.ts";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DB_PATH = path.resolve(__dirname, "../.local/prompt-lib.db");

let _db: Database.Database | null = null;

export function getDb(): Database.Database {
  if (_db) return _db;
  _db = new Database(DB_PATH);
  _db.pragma("journal_mode = WAL");
  _db.pragma("foreign_keys = ON");
  initSchema(_db);
  return _db;
}

function initSchema(db: Database.Database) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS images (
      id          TEXT PRIMARY KEY,
      storage_key TEXT NOT NULL,
      preview_key TEXT NOT NULL,
      thumbnail_key TEXT NOT NULL,
      url         TEXT NOT NULL,
      thumbnail_url TEXT NOT NULL,
      format      TEXT NOT NULL DEFAULT 'webp',
      width       INTEGER NOT NULL DEFAULT 0,
      height      INTEGER NOT NULL DEFAULT 0,
      size_bytes  INTEGER NOT NULL DEFAULT 0,
      dominant_color TEXT NOT NULL DEFAULT '#000000',
      prompt      TEXT NOT NULL,
      negative_prompt TEXT,
      model       TEXT,
      title       TEXT NOT NULL DEFAULT '',
      tags        TEXT NOT NULL DEFAULT '[]',
      created_at  TEXT NOT NULL,
      favorited   INTEGER NOT NULL DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS ref_images (
      id          TEXT PRIMARY KEY,
      image_id    TEXT NOT NULL,
      storage_key TEXT NOT NULL,
      url         TEXT NOT NULL,
      thumbnail_url TEXT NOT NULL,
      original_name TEXT NOT NULL DEFAULT '',
      FOREIGN KEY (image_id) REFERENCES images(id) ON DELETE CASCADE
    );

    CREATE INDEX IF NOT EXISTS idx_images_created ON images(created_at DESC);

    CREATE TABLE IF NOT EXISTS models (
      id          INTEGER PRIMARY KEY AUTOINCREMENT,
      name        TEXT NOT NULL UNIQUE,
      created_at  TEXT NOT NULL
    );
  `);
}

export function toImage(row: ImageRow): PromptImage {
  return {
    id: row.id,
    assetFamily: "stored_object",
    sourceType: "garage",
    storageKey: row.storage_key,
    previewKey: row.preview_key,
    thumbnailKey: row.thumbnail_key,
    url: row.url,
    thumbnailUrl: row.thumbnail_url,
    format: row.format as PromptImage["format"],
    width: row.width,
    height: row.height,
    sizeBytes: row.size_bytes,
    dominantColor: row.dominant_color,
    prompt: row.prompt,
    negativePrompt: row.negative_prompt ?? undefined,
    model: row.model ?? undefined,
    title: row.title,
    tags: JSON.parse(row.tags) as string[],
    refImages: row.ref_images ?? [],
    createdAt: row.created_at,
    favorited: row.favorited === 1,
  };
}

type ImageRow = {
  id: string;
  storage_key: string;
  preview_key: string;
  thumbnail_key: string;
  url: string;
  thumbnail_url: string;
  format: string;
  width: number;
  height: number;
  size_bytes: number;
  dominant_color: string;
  prompt: string;
  negative_prompt: string | null;
  model: string | null;
  title: string;
  tags: string;
  created_at: string;
  favorited: number;
  ref_images?: RefImage[];
};

export function listImages(): PromptImage[] {
  const db = getDb();
  const rows = db.prepare(`
    SELECT i.*,
      COALESCE(
        (SELECT json_group_array(
          json_object(
            'id', r.id,
            'storageKey', r.storage_key,
            'url', r.url,
            'thumbnailUrl', r.thumbnail_url,
            'originalName', r.original_name
          )
        ) FROM ref_images r WHERE r.image_id = i.id),
        '[]'
      ) AS ref_json
    FROM images i
    ORDER BY i.created_at DESC
  `).all() as (ImageRow & { ref_json: string })[];

  return rows.map((row) => ({
    ...toImage(row),
    refImages: JSON.parse(row.ref_json === "null" ? "[]" : row.ref_json) as RefImage[],
  }));
}

export function insertImage(image: PromptImage): void {
  const db = getDb();
  db.prepare(`
    INSERT INTO images (id, storage_key, preview_key, thumbnail_key, url, thumbnail_url,
      format, width, height, size_bytes, dominant_color, prompt, negative_prompt, model,
      title, tags, created_at, favorited)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `).run(
    image.id,
    image.storageKey,
    image.previewKey,
    image.thumbnailKey,
    image.url,
    image.thumbnailUrl,
    image.format,
    image.width,
    image.height,
    image.sizeBytes,
    image.dominantColor,
    image.prompt,
    image.negativePrompt ?? null,
    image.model ?? null,
    image.title,
    JSON.stringify(image.tags),
    image.createdAt,
    image.favorited ? 1 : 0,
  );

  for (const ref of image.refImages) {
    db.prepare(`
      INSERT INTO ref_images (id, image_id, storage_key, url, thumbnail_url, original_name)
      VALUES (?, ?, ?, ?, ?, ?)
    `).run(ref.id, image.id, ref.storageKey, ref.url, ref.thumbnailUrl, ref.originalName);
  }
}

export function deleteImage(id: string): void {
  const db = getDb();
  db.prepare("DELETE FROM ref_images WHERE image_id = ?").run(id);
  db.prepare("DELETE FROM images WHERE id = ?").run(id);
}

export function listModels(): string[] {
  const db = getDb();
  const rows = db.prepare("SELECT name FROM models ORDER BY created_at DESC").all() as { name: string }[];
  return rows.map((r) => r.name);
}

export function insertModel(name: string): void {
  const db = getDb();
  db.prepare("INSERT OR IGNORE INTO models (name, created_at) VALUES (?, ?)").run(name, new Date().toISOString());
}
