import { Copy, Trash2, X } from "lucide-react";
import { useEffect, useState } from "react";
import { CopyButton } from "./CopyButton";
import { useUIStore } from "../store/ui-store";
import type { PromptImage } from "../types/prompt-image";

type PromptModalProps = {
  onDelete: (id: string) => Promise<void>;
  isDeleting: boolean;
};

export function PromptModal({ onDelete, isDeleting }: PromptModalProps) {
  const selectedImage = useUIStore((s) => s.selectedImage);
  const setSelectedImage = useUIStore((s) => s.setSelectedImage);
  const setActiveTag = useUIStore((s) => s.setActiveTag);
  const [confirmDelete, setConfirmDelete] = useState(false);

  useEffect(() => {
    function handleKey(e: KeyboardEvent) {
      if (e.key === "Escape") setSelectedImage(null);
    }
    window.addEventListener("keydown", handleKey);
    return () => window.removeEventListener("keydown", handleKey);
  }, [setSelectedImage]);

  if (!selectedImage) return null;

  async function copyRefImage(url: string) {
    try {
      const img = new Image();
      img.crossOrigin = "anonymous";
      img.src = url;
      await new Promise<void>((resolve, reject) => {
        img.onload = () => resolve();
        img.onerror = () => reject(new Error("Failed to load image"));
      });
      const canvas = document.createElement("canvas");
      canvas.width = img.naturalWidth;
      canvas.height = img.naturalHeight;
      const ctx = canvas.getContext("2d")!;
      ctx.drawImage(img, 0, 0);
      canvas.toBlob(async (blob) => {
        if (!blob) return;
        await navigator.clipboard.write([
          new ClipboardItem({ [blob.type]: blob }),
        ]);
      }, "image/png");
    } catch (err) {
      console.error("Copy failed:", err);
    }
  }

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 backdrop-blur-sm p-4"
      onClick={() => setSelectedImage(null)}
    >
      <div
        className="relative w-full max-w-3xl max-h-[90vh] overflow-y-auto rounded-[28px] bg-white shadow-2xl"
        onClick={(e) => e.stopPropagation()}
      >
        {/* Close */}
        <button
          onClick={() => setSelectedImage(null)}
          className="absolute top-4 left-4 z-10 flex h-9 w-9 items-center justify-center rounded-full bg-white/90 backdrop-blur text-stone-500 shadow-sm hover:text-stone-900 transition-colors"
        >
          <X className="h-4 w-4" />
        </button>

        {/* Delete */}
        {confirmDelete ? (
          <div className="absolute top-4 right-4 z-10 flex items-center gap-2 bg-white/90 backdrop-blur rounded-xl shadow-sm px-3 py-2">
            <span className="text-xs text-stone-600 font-medium">Delete this image?</span>
            <button
              onClick={async () => { await onDelete(selectedImage.id); setSelectedImage(null); }}
              disabled={isDeleting}
              className="text-xs font-semibold text-red-600 hover:text-red-800 disabled:opacity-50"
            >
              {isDeleting ? "…" : "Yes, delete"}
            </button>
            <button
              onClick={() => setConfirmDelete(false)}
              className="text-xs text-stone-500 hover:text-stone-700"
            >
              Cancel
            </button>
          </div>
        ) : (
          <button
            onClick={() => setConfirmDelete(true)}
            className="absolute top-4 right-4 z-10 flex h-9 w-9 items-center justify-center rounded-full bg-white/90 backdrop-blur text-stone-400 shadow-sm hover:text-red-500 transition-colors"
          >
            <Trash2 className="h-4 w-4" />
          </button>
        )}

        {/* Image */}
        <div className="relative" style={{ backgroundColor: selectedImage.dominantColor }}>
          <img
            src={selectedImage.url}
            alt={selectedImage.title}
            className="w-full h-auto object-contain"
          />
        </div>

        {/* Content */}
        <div className="p-6 space-y-5">
          {/* Title + model */}
          <div className="flex items-start justify-between gap-4">
            <h2 className="font-serif text-2xl text-stone-900 leading-tight">
              {selectedImage.title || "Untitled"}
            </h2>
            {selectedImage.model && (
              <span className="shrink-0 rounded-full bg-violet-100 px-3 py-1 text-xs font-semibold text-violet-700">
                {selectedImage.model}
              </span>
            )}
          </div>

          {/* Prompt */}
          <div>
            <div className="flex items-center justify-between mb-2">
              <h3 className="text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">Prompt</h3>
              <CopyButton text={selectedImage.prompt} />
            </div>
            <p className="rounded-2xl bg-stone-50 border border-stone-100 px-4 py-3 text-sm text-stone-700 font-mono leading-relaxed whitespace-pre-wrap">
              {selectedImage.prompt}
            </p>
          </div>

          {/* Negative prompt */}
          {selectedImage.negativePrompt && (
            <div>
              <div className="flex items-center justify-between mb-2">
                <h3 className="text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">Negative prompt</h3>
                <CopyButton text={selectedImage.negativePrompt} />
              </div>
              <p className="rounded-2xl bg-red-50 border border-red-100 px-4 py-3 text-sm text-stone-600 font-mono leading-relaxed whitespace-pre-wrap">
                {selectedImage.negativePrompt}
              </p>
            </div>
          )}

          {/* Tags */}
          {selectedImage.tags.length > 0 && (
            <div>
              <h3 className="text-xs font-semibold uppercase tracking-[0.22em] text-stone-400 mb-2">Tags</h3>
              <div className="flex flex-wrap gap-1.5">
                {selectedImage.tags.map((tag) => (
                  <button
                    key={tag}
                    onClick={() => { setActiveTag(tag); setSelectedImage(null); }}
                    className="rounded-lg bg-emerald-50 border border-emerald-200 px-2.5 py-1 text-xs font-medium text-emerald-700 hover:bg-emerald-100 transition-colors"
                  >
                    {tag}
                  </button>
                ))}
              </div>
            </div>
          )}

          {/* Reference images */}
          {selectedImage.refImages.length > 0 && (
            <div>
              <h3 className="text-xs font-semibold uppercase tracking-[0.22em] text-stone-400 mb-2">
                Reference images ({selectedImage.refImages.length})
              </h3>
              <div className="grid grid-cols-3 sm:grid-cols-4 gap-3">
                {selectedImage.refImages.map((ref) => (
                  <div key={ref.id} className="relative group">
                    <img
                      src={ref.thumbnailUrl}
                      alt={ref.originalName}
                      className="w-full aspect-square object-cover rounded-xl border border-stone-200"
                    />
                    <button
                      onClick={() => copyRefImage(ref.url)}
                      title="Copy image to clipboard"
                      className="absolute inset-0 flex items-center justify-center bg-black/40 opacity-0 group-hover:opacity-100 transition-opacity rounded-xl"
                    >
                      <span className="text-white flex items-center gap-1.5">
                        <Copy className="h-4 w-4" />
                        <span className="text-xs font-medium">Copy</span>
                      </span>
                    </button>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
