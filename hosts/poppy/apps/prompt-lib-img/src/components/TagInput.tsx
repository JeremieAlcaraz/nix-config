import { Plus, X } from "lucide-react";
import { useRef, useState, type KeyboardEvent } from "react";

type TagInputProps = {
  value: string[];
  onChange: (tags: string[]) => void;
  suggestions: string[];
  placeholder?: string;
};

export function TagInput({
  value,
  onChange,
  suggestions,
  placeholder = "Add tags…",
}: TagInputProps) {
  const [inputValue, setInputValue] = useState("");
  const [isOpen, setIsOpen] = useState(false);
  const [highlighted, setHighlighted] = useState(0);
  const inputRef = useRef<HTMLInputElement>(null);
  const containerRef = useRef<HTMLDivElement>(null);

  function addTag(tag: string) {
    const trimmed = tag.trim().toLowerCase();
    if (trimmed && !value.includes(trimmed)) {
      onChange([...value, trimmed]);
    }
    setInputValue("");
    setIsOpen(false);
    inputRef.current?.focus();
  }

  function removeTag(tag: string) {
    onChange(value.filter((t) => t !== tag));
  }

  function handleKeyDown(e: KeyboardEvent<HTMLInputElement>) {
    if (e.key === "Enter" || e.key === ",") {
      e.preventDefault();
      if (isOpen && filteredSuggestions.length > 0) {
        addTag(filteredSuggestions[highlighted]);
      } else if (inputValue) {
        addTag(inputValue);
      }
    }
    if (e.key === "Backspace" && !inputValue && value.length > 0) {
      removeTag(value[value.length - 1]);
    }
    if (e.key === "ArrowDown") {
      e.preventDefault();
      setIsOpen(true);
      setHighlighted((i) => Math.min(i + 1, filteredSuggestions.length - 1));
    }
    if (e.key === "ArrowUp") {
      e.preventDefault();
      setHighlighted((i) => Math.max(i - 1, 0));
    }
    if (e.key === "Escape") {
      setIsOpen(false);
    }
  }

  const filteredSuggestions = suggestions.filter(
    (s) =>
      s.toLowerCase().includes(inputValue.toLowerCase()) &&
      !value.includes(s),
  );

  const showDropdown = isOpen && filteredSuggestions.length > 0;

  return (
    <div ref={containerRef} className="relative">
      <div
        className="flex min-h-[46px] flex-wrap items-center gap-1.5 rounded-2xl border border-stone-200 bg-white px-3 py-2 transition-colors focus-within:border-stone-400 cursor-text"
        onClick={() => inputRef.current?.focus()}
      >
        {value.map((tag) => (
          <span
            key={tag}
            className="inline-flex items-center gap-1 rounded-lg bg-stone-100 px-2.5 py-1 text-xs font-medium text-stone-700"
          >
            {tag}
            <button
              type="button"
              onClick={(e) => { e.stopPropagation(); removeTag(tag); }}
              className="rounded-full text-stone-400 hover:text-stone-700 transition-colors"
              tabIndex={-1}
            >
              <X className="h-3 w-3" />
            </button>
          </span>
        ))}
        <input
          ref={inputRef}
          value={inputValue}
          onChange={(e) => { setInputValue(e.target.value); setIsOpen(true); setHighlighted(0); }}
          onFocus={() => setIsOpen(true)}
          onKeyDown={handleKeyDown}
          placeholder={value.length === 0 ? placeholder : ""}
          className="min-w-[120px] flex-1 bg-transparent text-sm text-stone-900 outline-none placeholder:text-stone-400"
        />
      </div>

      {showDropdown && (
        <div className="absolute left-0 right-0 top-full z-50 mt-1.5 overflow-hidden rounded-2xl border border-stone-200 bg-white shadow-[0_8px_30px_rgba(28,25,23,0.12)]">
          <ul className="py-1.5">
            {filteredSuggestions.map((s, i) => (
              <li key={s}>
                <button
                  type="button"
                  onPointerDown={(e) => { e.preventDefault(); addTag(s); }}
                  className={`flex w-full items-center gap-2 px-3 py-2 text-sm transition-colors ${
                    i === highlighted ? "bg-stone-100 text-stone-900" : "text-stone-700 hover:bg-stone-50"
                  }`}
                >
                  <span className="flex h-5 w-5 items-center justify-center rounded-md bg-stone-900 text-white flex-shrink-0">
                    <Plus className="h-3 w-3" />
                  </span>
                  {s}
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}
