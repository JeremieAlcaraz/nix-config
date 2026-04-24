import type { PromptImage } from "../types/prompt-image";
import { ImageCard } from "./ImageCard";

export function ImageGrid({ images }: { images: PromptImage[] }) {
  if (images.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center py-32 text-center px-4">
        <div className="w-24 h-24 bg-stone-100 rounded-full flex items-center justify-center mb-6">
          <span className="text-4xl">🖼️</span>
        </div>
        <h2 className="text-2xl font-serif text-stone-900 mb-2">No images yet</h2>
        <p className="text-stone-500 max-w-sm text-sm">
          Drop images here or click <strong>Add image</strong> to upload your first AI generation.
        </p>
      </div>
    );
  }

  return (
    <div className="w-full max-w-7xl mx-auto px-4 py-8">
      <div className="columns-1 sm:columns-2 md:columns-3 lg:columns-4 gap-5">
        {images.map((item) => (
          <ImageCard key={item.id} item={item} />
        ))}
      </div>
    </div>
  );
}
