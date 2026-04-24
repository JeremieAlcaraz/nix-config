import { useEffect, useRef, useState } from "react";
import { ChevronDown, Loader2, Plus, X } from "lucide-react";

type ModelInputProps = {
  value: string;
  onChange: (v: string) => void;
  models: string[];
  onAdd: (name: string) => Promise<void>;
};

export function ModelInput({ value, onChange, models, onAdd }: ModelInputProps) {
  const [open, setOpen] = useState(false);
  const [saving, setSaving] = useState(false);
  const [savedKey, setSavedKey] = useState<string | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const containerRef = useRef<HTMLDivElement>(null);

  // Close dropdown on outside click
  useEffect(() => {
    function handleClick(e: MouseEvent) {
      if (containerRef.current && !containerRef.current.contains(e.target as Node)) {
        setOpen(false);
      }
    }
    document.addEventListener("mousedown", handleClick);
    return () => document.removeEventListener("mousedown", handleClick);
  }, []);

  // Filter models by typed value
  const filtered = value.trim()
    ? models.filter((m) => m.toLowerCase().includes(value.toLowerCase()))
    : models;

  async function handleSelect(model: string) {
    onChange(model);
    setOpen(false);
    inputRef.current?.blur();
  }

  async function handleSave() {
    const v = value.trim();
    if (!v) return;
    setSaving(true);
    try {
      await onAdd(v);
      setSavedKey(v);
      setTimeout(() => setSavedKey(null), 2000);
    } catch {
      // ignore
    } finally {
      setSaving(false);
    }
  }

  function handleKeyDown(e: React.KeyboardEvent<HTMLInputElement>) {
    if (e.key === "Enter") {
      e.preventDefault();
      handleSave();
    }
    if (e.key === "Escape") {
      setOpen(false);
      inputRef.current?.blur();
    }
  }

  const isSaved = savedKey !== null;

  return (
    <div ref={containerRef} className="relative">
      <div className="flex gap-2">
        {/* Input */}
        <div className="relative flex-1">
          <input
            ref={inputRef}
            value={value}
            onChange={(e) => onChange(e.target.value)}
            onKeyDown={handleKeyDown}
            onFocus={() => setOpen(true)}
            className="w-full rounded-2xl border border-stone-200 bg-white pl-4 pr-9 py-3 text-sm text-stone-900 outline-none transition-colors focus:border-stone-400"
            placeholder="flux, midjourney, sdxl..."
          />
          {/* Dropdown chevron */}
          <button
            type="button"
            onClick={() => { setOpen((o) => !o); inputRef.current?.focus(); }}
            className="absolute right-3 top-1/2 -translate-y-1/2 text-stone-400 hover:text-stone-600 transition-colors"
          >
            <ChevronDown className={`h-4 w-4 transition-transform ${open ? "rotate-180" : ""}`} />
          </button>
        </div>

        {/* Save / saved indicator */}
        {saving ? (
          <div className="flex items-center gap-1.5 rounded-2xl bg-stone-100 px-4 py-3 text-xs text-stone-500">
            <Loader2 className="h-3.5 w-3.5 animate-spin" />
            Saving
          </div>
        ) : isSaved ? (
          <div className="flex items-center gap-1.5 rounded-2xl bg-green-50 border border-green-200 px-4 py-3 text-xs text-green-700">
            <Plus className="h-3.5 w-3.5" />
            Saved
            <button
              onClick={() => setSavedKey(null)}
              className="ml-0.5 rounded-full hover:bg-green-100 p-0.5 transition-colors"
            >
              <X className="h-3 w-3" />
            </button>
          </div>
        ) : value.trim() && !models.includes(value.trim()) ? (
          <button
            type="button"
            onClick={handleSave}
            className="flex items-center gap-1.5 rounded-2xl bg-stone-900 px-4 py-3 text-xs text-white hover:bg-stone-700 transition-colors"
          >
            <Plus className="h-3.5 w-3.5" />
            Save
          </button>
        ) : null}
      </div>

      {/* Dropdown */}
      {open && (
        <div className="absolute z-50 mt-1.5 w-full rounded-2xl border border-stone-200 bg-white shadow-lg overflow-hidden">
          {filtered.length === 0 && !value.trim() ? (
            <p className="px-4 py-3 text-xs text-stone-400">No models saved yet — type and press Enter</p>
          ) : filtered.length === 0 ? (
            <p className="px-4 py-3 text-xs text-stone-400">No match — press Enter to save "{value}"</p>
          ) : (
            <ul className="max-h-48 overflow-y-auto py-1">
              {filtered.map((model) => (
                <li key={model}>
                  <button
                    type="button"
                    onClick={() => handleSelect(model)}
                    className="w-full text-left px-4 py-2.5 text-sm text-stone-700 hover:bg-stone-50 transition-colors"
                  >
                    {model}
                  </button>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </div>
  );
}
