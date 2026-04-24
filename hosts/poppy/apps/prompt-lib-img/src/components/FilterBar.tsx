import { useUIStore } from "../store/ui-store";
import type { PromptImage } from "../types/prompt-image";

type FilterBarProps = {
  images: PromptImage[];
  resultsCount: number;
};

export function FilterBar({ images, resultsCount }: FilterBarProps) {
  const activeTag = useUIStore((s) => s.activeTag);
  const setActiveTag = useUIStore((s) => s.setActiveTag);

  const allTags = Array.from(
    new Set(images.flatMap((img) => img.tags))
  ).sort();

  return (
    <div className="flex items-center justify-between w-full max-w-3xl mx-auto mt-1.5 px-1">
      <div className="flex items-center gap-1 overflow-x-auto hide-scrollbar">
        {allTags.slice(0, 12).map((tag) => (
          <button
            key={tag}
            onClick={() => setActiveTag(activeTag === tag ? null : tag)}
            className={`px-2.5 py-0.5 rounded-full text-xs font-medium whitespace-nowrap transition-colors ${
              activeTag === tag
                ? "bg-emerald-100 text-emerald-700"
                : "text-stone-400 hover:text-stone-700 hover:bg-stone-100"
            }`}
          >
            {tag}
          </button>
        ))}
      </div>
      <div className="text-xs text-stone-400 whitespace-nowrap pl-3">
        {resultsCount} image{resultsCount !== 1 ? "s" : ""}
      </div>
    </div>
  );
}
