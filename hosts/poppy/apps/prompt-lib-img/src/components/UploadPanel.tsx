import { ExternalLink, ImagePlus, Loader2, Plus, Upload, X } from "lucide-react";
import { useRef, useState, type DragEvent, type FormEvent } from "react";
import { TagInput } from "./TagInput";
import { ModelInput } from "./ModelInput";
import { useUIStore } from "../store/ui-store";
import { useModels } from "../hooks/useModels";
import type { UploadInput } from "../hooks/useImages";

type UploadPanelProps = {
  onUpload: (input: UploadInput) => Promise<void>;
  isUploading: boolean;
  tagSuggestions: string[];
  allTags: string[];
};

export function UploadPanel({ onUpload, isUploading, tagSuggestions, allTags }: UploadPanelProps) {
  const { models, addModel } = useModels();
  const setUploadOpen = useUIStore((s) => s.setUploadOpen);
  const [mode, setMode] = useState<"upload" | "external">("upload");
  const [imageFile, setImageFile] = useState<File | null>(null);
  const [refFiles, setRefFiles] = useState<File[]>([]);
  const [preview, setPreview] = useState<string | null>(null);
  const [prompt, setPrompt] = useState("");
  const [negativePrompt, setNegativePrompt] = useState("");
  const [model, setModel] = useState("");
  const [title, setTitle] = useState("");
  const [tags, setTags] = useState<string[]>([]);
  const [isDragOver, setIsDragOver] = useState(false);
  const imageInputRef = useRef<HTMLInputElement>(null);
  const refInputRef = useRef<HTMLInputElement>(null);
  const mainRef = useRef<HTMLDivElement>(null);

  function handleImageFile(file: File) {
    if (!file.type.startsWith("image/")) return;
    setImageFile(file);
    setTitle(file.name.replace(/\.[^.]+$/, ""));
    const url = URL.createObjectURL(file);
    setPreview(url);
  }

  function handleRefFiles(files: FileList | File[]) {
    const valid = Array.from(files).filter((f) => f.type.startsWith("image/"));
    setRefFiles((prev) => [...prev, ...valid]);
  }

  function removeRef(idx: number) {
    setRefFiles((prev) => prev.filter((_, i) => i !== idx));
  }

  function handleDropMain(e: DragEvent<HTMLDivElement>) {
    e.preventDefault();
    setIsDragOver(false);
    const file = e.dataTransfer.files[0];
    if (file) handleImageFile(file);
  }

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (!imageFile || !prompt.trim()) return;
    await onUpload({ image: imageFile, prompt: prompt.trim(), negativePrompt: negativePrompt || undefined, model: model || undefined, tags, title: title || undefined, refs: refFiles.length > 0 ? refFiles : undefined });
    // Reset
    setImageFile(null); setRefFiles([]); setPreview(null);
    setPrompt(""); setNegativePrompt(""); setModel(""); setTitle(""); setTags([]);
    setUploadOpen(false);
  }

  return (
    <div className="fixed inset-0 z-40 flex items-center justify-center bg-black/40 backdrop-blur-sm p-4">
      <div ref={mainRef} className="relative w-full max-w-2xl overflow-hidden rounded-[32px] border border-stone-200 bg-[#f7f4ef] shadow-[0_30px_80px_rgba(28,25,23,0.22)] max-h-[90vh] overflow-y-auto">
        {/* Header */}
        <div className="border-b border-stone-200 bg-white/80 px-6 py-5 backdrop-blur sticky top-0 z-10">
          <div className="flex items-start justify-between gap-4">
            <div>
              <p className="text-xs font-semibold uppercase tracking-[0.28em] text-stone-400">Add image</p>
              <h2 className="mt-2 font-serif text-3xl text-stone-900">Upload Prompt</h2>
              <p className="mt-2 max-w-lg text-sm text-stone-600">
                Upload an AI-generated image with its prompt for future reference.
              </p>
            </div>
            <button
              onClick={() => setUploadOpen(false)}
              className="rounded-full border border-stone-200 bg-white p-2 text-stone-500 hover:text-stone-900 transition-colors"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>

        <form onSubmit={(e) => void handleSubmit(e)} className="p-6 space-y-5">
          {/* Image drop zone */}
          <div
            onDragOver={(e) => { e.preventDefault(); setIsDragOver(true); }}
            onDragLeave={() => setIsDragOver(false)}
            onDrop={(e) => handleDropMain(e)}
            onClick={() => imageInputRef.current?.click()}
            className={`relative flex flex-col items-center justify-center rounded-[24px] border-2 border-dashed transition-colors cursor-pointer ${
              isDragOver ? "border-orange-400 bg-orange-50" : "border-stone-300 bg-white/60 hover:border-stone-400"
            }`}
            style={{ minHeight: 180 }}
          >
            {preview ? (
              <div className="relative w-full">
                <img src={preview} alt="preview" className="max-h-48 w-full object-contain rounded-[20px] p-2" />
                <button
                  type="button"
                  onClick={(e) => { e.stopPropagation(); setImageFile(null); setPreview(null); }}
                  className="absolute top-4 right-4 flex h-7 w-7 items-center justify-center rounded-full bg-white/90 text-stone-500 shadow-sm hover:text-stone-900"
                >
                  <X className="h-4 w-4" />
                </button>
              </div>
            ) : (
              <>
                <div className="flex h-14 w-14 items-center justify-center rounded-2xl bg-stone-900 text-white">
                  {isUploading ? <Loader2 className="h-6 w-6 animate-spin" /> : <ImagePlus className="h-6 w-6" />}
                </div>
                <p className="mt-4 text-sm font-medium text-stone-700">Drop image or click to browse</p>
                <p className="mt-1 text-xs text-stone-400">webp, png, jpeg</p>
              </>
            )}
            <input
              ref={imageInputRef}
              type="file"
              accept="image/webp,image/png,image/jpeg"
              className="hidden"
              onChange={(e) => { const f = e.target.files?.[0]; if (f) handleImageFile(f); }}
            />
          </div>

          {/* Prompt */}
          <div>
            <label className="mb-2 block text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">
              Prompt <span className="text-red-400">*</span>
            </label>
            <textarea
              value={prompt}
              onChange={(e) => setPrompt(e.target.value)}
              rows={4}
              required
              className="w-full rounded-2xl border border-stone-200 bg-white px-4 py-3 text-sm text-stone-900 outline-none transition-colors focus:border-stone-400 resize-none"
              placeholder="A majestic lion in golden savanna light, cinematic composition, 8k..."
            />
          </div>

          {/* Negative prompt */}
          <div>
            <label className="mb-2 block text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">
              Negative prompt
            </label>
            <textarea
              value={negativePrompt}
              onChange={(e) => setNegativePrompt(e.target.value)}
              rows={2}
              className="w-full rounded-2xl border border-stone-200 bg-white px-4 py-3 text-sm text-stone-900 outline-none transition-colors focus:border-stone-400 resize-none"
              placeholder="blurry, low quality, distorted..."
            />
          </div>

          {/* Model + Title row */}
          <div className="grid gap-4 sm:grid-cols-2">
            <div>
              <label className="mb-2 block text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">Model</label>
              <ModelInput
                value={model}
                onChange={setModel}
                models={models}
                onAdd={addModel}
              />
            </div>
            <div>
              <label className="mb-2 block text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">Title</label>
              <input
                value={title}
                onChange={(e) => setTitle(e.target.value)}
                className="w-full rounded-2xl border border-stone-200 bg-white px-4 py-3 text-sm text-stone-900 outline-none transition-colors focus:border-stone-400"
                placeholder="Optional short name"
              />
            </div>
          </div>

          {/* Tags */}
          <div>
            <label className="mb-2 block text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">Tags</label>
            <TagInput
              value={tags}
              onChange={setTags}
              suggestions={allTags}
              placeholder="landscape, portrait, concept art..."
            />
          </div>

          {/* Reference images */}
          <div>
            <label className="mb-2 block text-xs font-semibold uppercase tracking-[0.22em] text-stone-400">
              Reference images <span className="normal-case font-normal text-stone-400">(optional)</span>
            </label>
            <div
              onClick={() => refInputRef.current?.click()}
              className="flex items-center justify-center gap-2 rounded-2xl border-2 border-dashed border-stone-300 bg-white/40 py-4 text-sm text-stone-500 cursor-pointer hover:border-stone-400 transition-colors"
            >
              <Plus className="h-4 w-4" />
              Add reference images
            </div>
            <input
              ref={refInputRef}
              type="file"
              accept="image/*"
              multiple
              className="hidden"
              onChange={(e) => { if (e.target.files) handleRefFiles(e.target.files); }}
            />
            {refFiles.length > 0 && (
              <div className="mt-2 flex flex-wrap gap-2">
                {refFiles.map((f, i) => (
                  <div key={i} className="relative group">
                    <img
                      src={URL.createObjectURL(f)}
                      alt={f.name}
                      className="h-14 w-14 rounded-xl object-cover border border-stone-200"
                    />
                    <button
                      type="button"
                      onClick={() => removeRef(i)}
                      className="absolute -top-1.5 -right-1.5 flex h-5 w-5 items-center justify-center rounded-full bg-red-500 text-white shadow-sm opacity-0 group-hover:opacity-100 transition-opacity"
                    >
                      <X className="h-3 w-3" />
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>

          {/* Actions */}
          <div className="flex items-center justify-end gap-3 pt-2">
            <button
              type="button"
              onClick={() => setUploadOpen(false)}
              className="rounded-2xl border border-stone-200 bg-white px-5 py-2.5 text-sm font-medium text-stone-600 transition-colors hover:bg-stone-50"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={isUploading || !imageFile || !prompt.trim()}
              className="inline-flex items-center gap-2 rounded-2xl bg-stone-900 px-6 py-2.5 text-sm font-medium text-white transition-colors hover:bg-stone-800 disabled:cursor-not-allowed disabled:opacity-50"
            >
              {isUploading ? <Loader2 className="h-4 w-4 animate-spin" /> : <Upload className="h-4 w-4" />}
              {isUploading ? "Uploading…" : "Upload"}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}
