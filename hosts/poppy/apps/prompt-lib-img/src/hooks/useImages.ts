import { useEffect, useState } from "react";
import type { PromptImage } from "../types/prompt-image";

type ImagesResponse = { images: PromptImage[] };
type UploadResponse = { image: PromptImage };

export type UploadInput = {
  image: File;
  prompt: string;
  negativePrompt?: string;
  model?: string;
  tags?: string[];
  title?: string;
  refs?: File[];
};

export function useImages() {
  const [images, setImages] = useState<PromptImage[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [isMutating, setIsMutating] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function refresh() {
    try {
      setError(null);
      const res = await fetch("/api/images");
      if (!res.ok) throw new Error("Failed to fetch images.");
      const data = (await res.json()) as ImagesResponse;
      setImages(data.images);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Unknown error.");
    } finally {
      setIsLoading(false);
    }
  }

  useEffect(() => {
    refresh();
  }, []);

  async function upload(input: UploadInput): Promise<void> {
    setIsMutating(true);
    setError(null);

    try {
      const form = new FormData();
      form.append("image", input.image);
      form.append("prompt", input.prompt);
      if (input.negativePrompt) form.append("negativePrompt", input.negativePrompt);
      if (input.model) form.append("model", input.model);
      if (input.tags?.length) form.append("tags", input.tags.join(","));
      if (input.title) form.append("title", input.title);
      for (const ref of input.refs ?? []) {
        form.append("refs", ref);
      }

      const res = await fetch("/api/upload", { method: "POST", body: form });
      if (!res.ok) throw new Error("Upload failed.");

      const data = (await res.json()) as UploadResponse;
      setImages((prev) => [data.image, ...prev]);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Upload failed.");
      throw err;
    } finally {
      setIsMutating(false);
    }
  }

  async function removeImage(id: string): Promise<void> {
    setIsMutating(true);
    setError(null);
    try {
      const res = await fetch(`/api/images/${encodeURIComponent(id)}`, { method: "DELETE" });
      if (!res.ok) throw new Error("Delete failed.");
      setImages((prev) => prev.filter((img) => img.id !== id));
    } catch (err) {
      setError(err instanceof Error ? err.message : "Delete failed.");
      throw err;
    } finally {
      setIsMutating(false);
    }
  }

  return { images, isLoading, isMutating, error, refresh, upload, removeImage };
}
