import { useUIStore } from "../store/ui-store";
import type { PromptImage } from "../types/prompt-image";

export function ImageCard({ item }: { item: PromptImage }) {
  const setSelectedImage = useUIStore((s) => s.setSelectedImage);
  const setActiveTag = useUIStore((s) => s.setActiveTag);

  return (
    <div
      onClick={() => setSelectedImage(item)}
      className="group relative break-inside-avoid mb-5 cursor-pointer rounded-2xl overflow-hidden bg-white shadow-sm border border-stone-100 hover:shadow-md transition-all duration-300"
    >
      {/* Image */}
      <div className="relative overflow-hidden" style={{ backgroundColor: item.dominantColor }}>
        <img
          src={item.thumbnailUrl}
          alt={item.title}
          width={item.width}
          height={item.height}
          loading="lazy"
          className="w-full h-auto object-cover transition-transform duration-500 group-hover:scale-105"
        />

        {/* Hover overlay */}
        <div className="absolute inset-0 bg-gradient-to-t from-black/60 via-black/10 to-transparent opacity-0 group-hover:opacity-100 transition-opacity duration-300 flex flex-col justify-end p-3">
          <p className="text-white text-xs font-medium line-clamp-2 leading-snug">
            {item.prompt}
          </p>
        </div>
      </div>

      {/* Footer */}
      <div className="px-3 py-2.5 flex items-center gap-2 flex-wrap">
        {item.model && (
          <span className="text-[10px] font-semibold uppercase tracking-wider text-stone-400 bg-stone-100 rounded-full px-2 py-0.5">
            {item.model}
          </span>
        )}
        {item.tags.slice(0, 2).map((tag) => (
          <button
            key={tag}
            onClick={(e) => {
              e.stopPropagation();
              setActiveTag(tag);
            }}
            className="text-[10px] font-medium text-stone-500 bg-stone-100 rounded-full px-2 py-0.5 hover:bg-stone-200 transition-colors"
          >
            {tag}
          </button>
        ))}
        {item.refImages.length > 0 && (
          <span className="ml-auto text-[10px] text-stone-400">
            {item.refImages.length} ref{item.refImages.length > 1 ? "s" : ""}
          </span>
        )}
      </div>
    </div>
  );
}
