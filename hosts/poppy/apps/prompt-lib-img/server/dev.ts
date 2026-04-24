import dotenv from "dotenv";
import express from "express";
import { readFile } from "fs/promises";
import multer from "multer";
import path from "path";
import { fileURLToPath } from "url";
import {
  DeleteObjectCommand,
  GetObjectCommand,
  PutObjectCommand,
  S3Client,
} from "@aws-sdk/client-s3";
import { createServer as createViteServer } from "vite";
import { getDb, listImages, insertImage, deleteImage, listModels, insertModel } from "./db";
import type { PromptImage, RefImage } from "../src/types/prompt-image.ts";

// Charge .env puis .local/garage/s3.env (prioritaire)
dotenv.config();
{
  const s3EnvPath = path.resolve(process.cwd(), ".local/garage/s3.env");
  try {
    const content = await readFile(s3EnvPath, "utf8");
    for (const line of content.split("\n")) {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) continue;
      const eqIdx = trimmed.indexOf("=");
      if (eqIdx < 0) continue;
      const key = trimmed.slice(0, eqIdx).trim();
      const val = trimmed.slice(eqIdx + 1).trim().replace(/^["']|["']$/g, "");
      if (key && !process.env[key]) process.env[key] = val;
    }
  } catch {
    // s3.env absent, on continue avec .env ou les vars système
  }
}

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, "..");
const port = Number(process.env.API_PORT ?? 3006);

const storageConfig = {
  endpoint: process.env.GARAGE_S3_ENDPOINT ?? "http://127.0.0.1:3900",
  bucket: process.env.GARAGE_BUCKET ?? "prompt-lib-dev",
  accessKeyId: process.env.GARAGE_ACCESS_KEY_ID ?? "",
  secretAccessKey: process.env.GARAGE_SECRET_ACCESS_KEY ?? "",
  region: process.env.GARAGE_REGION ?? "garage",
};

const s3 = new S3Client({
  endpoint: storageConfig.endpoint,
  region: storageConfig.region,
  credentials: {
    accessKeyId: storageConfig.accessKeyId,
    secretAccessKey: storageConfig.secretAccessKey,
  },
  forcePathStyle: true,
});

const upload = multer({ storage: multer.memoryStorage() });

async function serveStorageObject(key: string, res: express.Response): Promise<void> {
  const object = await s3.send(
    new GetObjectCommand({ Bucket: storageConfig.bucket, Key: key }),
  );
  const bytes = await object.Body?.transformToByteArray();
  if (!bytes) {
    res.status(404).json({ error: "Object not found." });
    return;
  }
  res.set("Content-Type", object.ContentType ?? "application/octet-stream");
  res.set("Cache-Control", "private, max-age=60");
  res.end(Buffer.from(bytes));
}

async function createServer() {
  // Init DB early
  getDb();

  const app = express();
  app.use(express.json());

  const vite = await createViteServer({
    root,
    server: {
      middlewareMode: true,
      host: "0.0.0.0",
      port,
      hmr: true,
    },
    appType: "custom",
  });

  app.get("/api/health", (_req, res) => {
    res.json({ ok: true });
  });

  app.get("/api/images", (_req, res) => {
    try {
      const images = listImages();
      res.json({ images });
    } catch (error) {
      console.error(error);
      res.status(500).json({ error: "Failed to list images." });
    }
  });

  app.get("/api/manifest", (_req, res) => {
    try {
      const images = listImages();
      res.json({ version: 1, updatedAt: new Date().toISOString(), items: images });
    } catch (error) {
      console.error(error);
      res.status(500).json({ error: "Failed to read manifest." });
    }
  });

  app.get("/api/models", (_req, res) => {
    try {
      const models = listModels();
      res.json({ models });
    } catch (error) {
      console.error(error);
      res.status(500).json({ error: "Failed to list models." });
    }
  });

  app.post("/api/models", express.json(), (req, res) => {
    const { name } = req.body ?? {};
    if (!name || typeof name !== "string" || !name.trim()) {
      res.status(400).json({ error: "name is required." });
      return;
    }
    try {
      insertModel(name.trim());
      res.status(201).json({ ok: true });
    } catch (error) {
      console.error(error);
      res.status(500).json({ error: "Failed to save model." });
    }
  });

  app.post(
    "/api/upload",
    upload.fields([{ name: "image", maxCount: 1 }, { name: "refs" }]),
    async (req, res) => {
      const files = req.files as Record<string, Express.Multer.File[]> | undefined;
      const imageFiles = files?.["image"] ?? [];
      if (imageFiles.length === 0) {
        res.status(400).json({ error: "No image uploaded." });
        return;
      }

      const { prompt, negativePrompt, model, tags, title } = req.body ?? {};
      if (!prompt || typeof prompt !== "string") {
        res.status(400).json({ error: "prompt is required." });
        return;
      }

      try {
        const { default: sharp } = await import("sharp");
        const { randomUUID } = await import("crypto");

        const id = randomUUID();
        const imageFile = imageFiles[0];
        const ext = imageFile.originalname.split(".").pop()?.toLowerCase() ?? "webp";

        const originalKey = `images/${id}/original.${ext}`;
        const previewKey = `images/${id}/preview.webp`;
        const thumbnailKey = `images/${id}/thumbnail.webp`;

        const metadata = await sharp(imageFile.buffer).metadata();

        const previewBuf = await sharp(imageFile.buffer)
          .resize({ width: 600, withoutEnlargement: true })
          .webp({ quality: 85 })
          .toBuffer();

        const thumbBuf = await sharp(imageFile.buffer)
          .resize({ width: 300, withoutEnlargement: true })
          .webp({ quality: 80 })
          .toBuffer();

        const { data: px } = await sharp(imageFile.buffer)
          .resize(1, 1)
          .raw()
          .toBuffer({ resolveWithObject: true });
        const dominantColor = `#${px[0].toString(16).padStart(2, "0")}${px[1].toString(16).padStart(2, "0")}${px[2].toString(16).padStart(2, "0")}`;

        // Upload to Garage
        await Promise.all([
          s3.send(new PutObjectCommand({ Bucket: storageConfig.bucket, Key: originalKey, Body: imageFile.buffer, ContentType: imageFile.mimetype })),
          s3.send(new PutObjectCommand({ Bucket: storageConfig.bucket, Key: previewKey, Body: previewBuf, ContentType: "image/webp" })),
          s3.send(new PutObjectCommand({ Bucket: storageConfig.bucket, Key: thumbnailKey, Body: thumbBuf, ContentType: "image/webp" })),
        ]);

        // Ref images
        const refFiles = files?.["refs"] ?? [];
        const refImages: RefImage[] = [];

        for (const refFile of refFiles) {
          const refId = randomUUID();
          const refKey = `images/${id}/refs/${refId}.webp`;
          const refThumbKey = `images/${id}/refs/${refId}_thumb.webp`;

          const [refBuf, refThumbBuf] = await Promise.all([
            sharp(refFile.buffer).resize({ width: 600, withoutEnlargement: true }).webp({ quality: 85 }).toBuffer(),
            sharp(refFile.buffer).resize({ width: 300, withoutEnlargement: true }).webp({ quality: 80 }).toBuffer(),
          ]);

          await Promise.all([
            s3.send(new PutObjectCommand({ Bucket: storageConfig.bucket, Key: refKey, Body: refBuf, ContentType: "image/webp" })),
            s3.send(new PutObjectCommand({ Bucket: storageConfig.bucket, Key: refThumbKey, Body: refThumbBuf, ContentType: "image/webp" })),
          ]);

          refImages.push({
            id: refId,
            storageKey: refKey,
            url: `/api/storage/${encodeURIComponent(refKey)}`,
            thumbnailUrl: `/api/storage/${encodeURIComponent(refThumbKey)}`,
            originalName: refFile.originalname,
          });
        }

        const parsedTags: string[] = typeof tags === "string"
          ? tags.split(",").map((t: string) => t.trim()).filter(Boolean)
          : [];

        // Auto-add model as tag
        if (model && typeof model === "string" && model.trim()) {
          const modelTag = model.trim().toLowerCase();
          if (!parsedTags.includes(modelTag)) parsedTags.push(modelTag);
        }

        const item: PromptImage = {
          id,
          assetFamily: "stored_object",
          sourceType: "garage",
          storageKey: originalKey,
          previewKey,
          thumbnailKey,
          url: `/api/storage/${encodeURIComponent(previewKey)}`,
          thumbnailUrl: `/api/storage/${encodeURIComponent(thumbnailKey)}`,
          format: (ext === "png" || ext === "jpeg" || ext === "jpg" ? (ext === "jpg" ? "jpeg" : ext) : "webp") as PromptImage["format"],
          width: metadata.width ?? 0,
          height: metadata.height ?? 0,
          sizeBytes: imageFile.size,
          dominantColor,
          prompt,
          negativePrompt: negativePrompt ?? undefined,
          model: model ?? undefined,
          refImages,
          title: title ?? imageFile.originalname,
          tags: parsedTags,
          createdAt: new Date().toISOString(),
        };

        insertImage(item);
        res.status(201).json({ image: item });
      } catch (error) {
        console.error(error);
        res.status(500).json({ error: "Upload failed." });
      }
    },
  );

  app.delete("/api/images/:id", async (req, res) => {
    const id = decodeURIComponent(req.params.id);
    try {
      const images = listImages();
      const image = images.find((i) => i.id === id);
      if (!image) {
        res.status(404).json({ error: "Image not found." });
        return;
      }
      // Delete from Garage (ignore errors if key doesn't exist)
      async function deleteIfExists(key: string) {
        try {
          await s3.send(new DeleteObjectCommand({ Bucket: storageConfig.bucket, Key: key }));
        } catch {
          // Key not found in Garage, skip
        }
      }
      await Promise.all([
        deleteIfExists(image.storageKey),
        deleteIfExists(image.previewKey),
        deleteIfExists(image.thumbnailKey),
        ...(image.refImages ?? []).map((ref) => deleteIfExists(ref.storageKey)),
      ]);
      // Delete from DB
      deleteImage(id);
      res.json({ ok: true });
    } catch (error) {
      console.error("Delete error:", error);
      res.status(500).json({ error: "Delete failed." });
    }
  });

  app.get(/^\/api\/storage\/(.+)$/, async (req, res) => {
    const key = decodeURIComponent(req.params[0]);
    try {
      await serveStorageObject(key, res);
    } catch {
      res.status(404).json({ error: "Object not found." });
    }
  });

  app.use(vite.middlewares);

  app.use(async (req, res, next) => {
    if (req.originalUrl.startsWith("/api/")) { next(); return; }
    try {
      const template = await vite.transformIndexHtml(
        req.originalUrl,
        await readFile(path.resolve(root, "index.html"), "utf8"),
      );
      res.status(200).set({ "Content-Type": "text/html" }).end(template);
    } catch (error) {
      vite.ssrFixStacktrace(error as Error);
      next(error);
    }
  });

  app.listen(port, "0.0.0.0", () => {
    console.log(`prompt-lib dev server on http://127.0.0.1:${port}`);
  });
}

createServer().catch((error) => {
  console.error(error);
  process.exit(1);
});
