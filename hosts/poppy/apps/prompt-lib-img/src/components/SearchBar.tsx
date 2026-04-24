import { Search, X } from "lucide-react";
import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { applySuggestion, getSearchSuggestions } from "../lib/search-suggestions";
import type { PromptImage } from "../types/prompt-image";
import type { SearchSuggestion } from "../types/search";
import { useUIStore } from "../store/ui-store";

const TOKEN_COLORS: Record<string, string> = {
  "tag:": "text-emerald-600",
  "model:": "text-violet-600",
  "-": "text-red-500",
};

function colorToken(token: string): string {
  for (const [prefix, cls] of Object.entries(TOKEN_COLORS)) {
    if (token.startsWith(prefix)) return cls;
  }
  return "text-stone-900";
}

function buildHTML(query: string): string {
  if (!query) return "";
  return query
    .split(/(\s+)/)
    .map((part) =>
      /^\s+$/.test(part)
        ? part
        : `<span class="${colorToken(part)}">${part}</span>`,
    )
    .join("");
}

function getCaretOffset(el: HTMLElement): number {
  const sel = window.getSelection();
  if (!sel || sel.rangeCount === 0) return 0;
  const range = sel.getRangeAt(0).cloneRange();
  range.selectNodeContents(el);
  range.setEnd(sel.getRangeAt(0).endContainer, sel.getRangeAt(0).endOffset);
  return range.toString().length;
}

function setCaretOffset(el: HTMLElement, offset: number) {
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  let remaining = offset;
  let node: Text | null = null;
  while ((node = walker.nextNode() as Text | null)) {
    if (remaining <= node.length) {
      const range = document.createRange();
      range.setStart(node, remaining);
      range.collapse(true);
      const sel = window.getSelection();
      sel?.removeAllRanges();
      sel?.addRange(range);
      return;
    }
    remaining -= node.length;
  }
}

export function SearchBar({ images }: { images: PromptImage[] }) {
  const { query, setQuery, activeTag, setActiveTag } = useUIStore();
  const editableRef = useRef<HTMLDivElement>(null);
  const containerRef = useRef<HTMLDivElement>(null);
  const internalUpdate = useRef(false);
  const isComposing = useRef(false);
  const tabJustFired = useRef(false);
  const queryLengthAtTab = useRef(0);

  const [isFocused, setIsFocused] = useState(false);
  const [ghostIndex, setGhostIndex] = useState(0);
  const [ghostPaused, setGhostPaused] = useState(false);

  const { suggestions } = useMemo(
    () => getSearchSuggestions(query, images),
    [query, images],
  );

  const ghostSuggestion: SearchSuggestion | null =
    isFocused && query.length > 0 && suggestions.length > 0 && !ghostPaused
      ? (suggestions[ghostIndex % suggestions.length] ?? null)
      : null;

  const ghostSuffix = useMemo(() => {
    if (!ghostSuggestion) return "";
    const completed = applySuggestion(query, ghostSuggestion.value);
    if (completed.toLowerCase().startsWith(query.toLowerCase())) {
      return completed.slice(query.length);
    }
    const lastSpace = query.lastIndexOf(" ");
    const lastWord = lastSpace === -1 ? query : query.slice(lastSpace + 1);
    const completedLastPart = lastSpace === -1 ? completed : completed.slice(lastSpace + 1);
    if (completedLastPart.toLowerCase().startsWith(lastWord.toLowerCase())) {
      return completedLastPart.slice(lastWord.length);
    }
    return "";
  }, [ghostSuggestion, query]);

  function commitGhost() {
    if (!ghostSuggestion) return;
    const next = applySuggestion(query, ghostSuggestion.value);
    tabJustFired.current = true;
    queryLengthAtTab.current = next.length;
    setGhostPaused(true);
    setQuery(next);
    if (editableRef.current) {
      editableRef.current.innerHTML = buildHTML(next);
      setCaretOffset(editableRef.current, next.length);
    }
  }

  useEffect(() => {
    if (internalUpdate.current) {
      internalUpdate.current = false;
      return;
    }
    const el = editableRef.current;
    if (!el) return;
    el.innerHTML = buildHTML(query);
    if (isFocused) setCaretOffset(el, query.length);
  }, [query, isFocused]);

  const handleInput = useCallback(() => {
    if (isComposing.current) return;
    const el = editableRef.current;
    if (!el) return;
    const raw = el.textContent?.replace(/\n/g, " ") ?? "";

    if (tabJustFired.current && raw.length >= queryLengthAtTab.current) {
      tabJustFired.current = false;
      const caretPos = getCaretOffset(el);
      el.innerHTML = buildHTML(raw);
      setCaretOffset(el, caretPos);
      return;
    }
    tabJustFired.current = false;
    internalUpdate.current = true;
    const caretPos = getCaretOffset(el);
    el.innerHTML = buildHTML(raw);
    setCaretOffset(el, caretPos);
    setQuery(raw);
    setGhostIndex(0);
    setGhostPaused(false);
  }, [setQuery]);

  const handleKeyDown = useCallback(
    (e: React.KeyboardEvent<HTMLDivElement>) => {
      if (e.key === "Tab" && ghostSuggestion) {
        e.preventDefault();
        commitGhost();
        return;
      }
      if (e.key === "ArrowRight" && ghostSuggestion) {
        const el = editableRef.current;
        if (!el) return;
        const caret = getCaretOffset(el);
        if (caret >= query.length) {
          e.preventDefault();
          commitGhost();
          return;
        }
      }
      if (e.key === "ArrowDown") {
        e.preventDefault();
        setGhostIndex((i) => i + 1);
        setGhostPaused(false);
      }
      if (e.key === "ArrowUp") {
        e.preventDefault();
        setGhostIndex((i) => Math.max(0, i - 1));
        setGhostPaused(false);
      }
      if (e.key === "Escape") {
        setQuery("");
        setActiveTag(null);
        editableRef.current?.blur();
      }
    },
    [ghostSuggestion, query, setQuery, setActiveTag],
  );

  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === "/" && document.activeElement !== editableRef.current) {
        e.preventDefault();
        const el = editableRef.current;
        if (el) {
          el.focus();
          setCaretOffset(el, query.length);
        }
      }
    };
    window.addEventListener("keydown", handleKeyDown);
    return () => window.removeEventListener("keydown", handleKeyDown);
  }, [query]);

  useEffect(() => {
    const handlePointerDown = (e: MouseEvent) => {
      if (!containerRef.current?.contains(e.target as Node)) setIsFocused(false);
    };
    window.addEventListener("mousedown", handlePointerDown);
    return () => window.removeEventListener("mousedown", handlePointerDown);
  }, []);

  const clearQuery = () => {
    setQuery("");
    setActiveTag(null);
    if (editableRef.current) editableRef.current.innerHTML = "";
    editableRef.current?.focus();
  };

  const hasInput = query.length > 0 || activeTag !== null;

  return (
    <div ref={containerRef} className="group w-full max-w-2xl">
      <div className="relative flex items-center rounded-2xl border border-stone-200 bg-white/80 shadow-sm backdrop-blur-md transition-all group-focus-within:border-orange-500/30 group-focus-within:ring-2 group-focus-within:ring-orange-500/20">
        <div className="relative flex items-center w-full">
          <div className="absolute left-4 flex items-center pointer-events-none">
            <Search className="h-5 w-5 text-stone-400 group-focus-within:text-orange-500 transition-colors" />
          </div>

          {/* Active tag chip */}
          {activeTag && (
            <div className="absolute left-11 flex items-center">
              <span className="inline-flex items-center gap-1 rounded-lg bg-emerald-100 px-2 py-0.5 text-xs font-medium text-emerald-700">
                tag:{activeTag}
                <button onClick={() => setActiveTag(null)} className="hover:text-emerald-900">
                  <X className="h-3 w-3" />
                </button>
              </span>
            </div>
          )}

          {/* Ghost text */}
          {ghostSuffix && (
            <div aria-hidden className="pointer-events-none absolute left-12 right-24 flex items-center overflow-hidden">
              <span className="text-base text-transparent whitespace-pre select-none">{query}</span>
              <span className="text-base text-stone-300 whitespace-pre select-none">{ghostSuffix}</span>
            </div>
          )}

          {/* Contenteditable input */}
          <div
            ref={editableRef}
            contentEditable
            suppressContentEditableWarning
            spellCheck={false}
            data-placeholder={activeTag ? "" : "Search prompts, tags, models…"}
            onFocus={() => setIsFocused(true)}
            onBlur={() => setIsFocused(false)}
            onInput={handleInput}
            onCompositionStart={() => { isComposing.current = true; }}
            onCompositionEnd={() => {
              isComposing.current = false;
              handleInput();
            }}
            onKeyDown={handleKeyDown}
            className={`w-full bg-transparent px-4 py-3.5 text-base text-stone-900 outline-none before:text-stone-400 empty:before:content-[attr(data-placeholder)] ${activeTag ? "pl-28" : "pl-12"} pr-10`}
          />

          {hasInput && (
            <button
              onClick={clearQuery}
              className="absolute right-3 flex h-7 w-7 items-center justify-center rounded-full bg-stone-100 text-stone-500 transition-colors hover:bg-stone-200"
            >
              <X className="h-3.5 w-3.5" />
            </button>
          )}
        </div>
      </div>

      {/* Suggestions dropdown */}
      {isFocused && suggestions.length > 0 && query.length > 0 && (
        <div className="absolute left-0 right-0 top-full z-50 mt-1.5 overflow-hidden rounded-2xl border border-stone-200 bg-white shadow-[0_8px_30px_rgba(28,25,23,0.12)]">
          <ul className="py-1.5">
            {suggestions.map((s, i) => (
              <li key={`${s.value}-${i}`}>
                <button
                  type="button"
                  onPointerDown={(e) => {
                    e.preventDefault();
                    const next = applySuggestion(query, s.value);
                    setQuery(next);
                    if (editableRef.current) {
                      editableRef.current.innerHTML = buildHTML(next);
                      setCaretOffset(editableRef.current, next.length);
                    }
                  }}
                  className="flex w-full items-center gap-2.5 px-3 py-2 text-sm text-stone-700 hover:bg-stone-50 transition-colors"
                >
                  <span className={`text-xs font-medium px-1.5 py-0.5 rounded-md ${
                    s.kind === "tag" ? "bg-emerald-100 text-emerald-700" :
                    s.kind === "model" ? "bg-violet-100 text-violet-700" :
                    "bg-stone-100 text-stone-500"
                  }`}>
                    {s.kind}
                  </span>
                  {s.label}
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}
