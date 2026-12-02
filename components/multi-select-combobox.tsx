"use client";

import { useState } from "react";
import { Check, ChevronsUpDown, X } from "@/components/phosphor-icons";
import { cn } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import {
  Popover,
  PopoverContent,
  PopoverTrigger,
} from "@/components/ui/popover";
import {
  Command,
  CommandEmpty,
  CommandGroup,
  CommandInput,
  CommandItem,
  CommandList,
} from "@/components/ui/command";

interface MultiSelectComboboxProps {
  options: readonly string[];
  selected: string[];
  onChange: (values: string[]) => void;
  placeholder: string;
  searchPlaceholder?: string;
  emptyText?: string;
  /** Show a short label/abbreviation for each option's badge instead of the full string */
  formatBadge?: (value: string) => string;
  className?: string;
  disabled?: boolean;
  ariaLabel?: string;
  single?: boolean;
}

export function MultiSelectCombobox({
  options,
  selected,
  onChange,
  placeholder,
  searchPlaceholder = "Type to search...",
  emptyText = "No matches found.",
  formatBadge,
  className,
  disabled = false,
  ariaLabel,
  single = false,
}: MultiSelectComboboxProps) {
  const [open, setOpen] = useState(false);

  const toggle = (value: string) => {
    if (disabled) return;
    if (single) { onChange([value]); setOpen(false); return; }
    if (selected.includes(value)) {
      onChange(selected.filter((v) => v !== value));
    } else {
      onChange([...selected, value]);
    }
  };

  const clearAll = (e: React.MouseEvent) => {
    e.stopPropagation();
    onChange([]);
  };

  return (
    <div className="relative min-w-0">
    <Popover open={open && !disabled} onOpenChange={(next) => { if (!disabled) setOpen(next); }}>
      <PopoverTrigger asChild>
        <Button
          type="button"
          disabled={disabled}
          variant="outline"
          role="combobox"
          aria-label={ariaLabel ?? placeholder}
          aria-expanded={open && !disabled}
          className={cn(
            "h-auto min-h-[42px] w-full justify-between px-2.5 py-1.5 font-normal hover:bg-background",
            "transition-all duration-150",
            selected.length > 0 && "border-primary/40 ring-1 ring-primary/10",
            selected.length > 0 && "pr-12",
            className
          )}
        >
          <div className="flex flex-1 flex-wrap items-center gap-1 overflow-hidden">
            {selected.length === 0 ? (
              <span className="truncate text-sm text-muted-foreground">
                {placeholder}
              </span>
            ) : selected.length <= 2 ? (
              selected.map((v) => (
                <Badge
                  key={v}
                  variant="secondary"
                  className="max-w-[140px] truncate font-normal"
                >
                  {formatBadge ? formatBadge(v) : v}
                </Badge>
              ))
            ) : (
              <Badge variant="secondary" className="font-normal">
                {selected.length} selected
              </Badge>
            )}
          </div>
          <div className="flex shrink-0 items-center gap-1">
            <ChevronsUpDown className="h-3.5 w-3.5 shrink-0 opacity-50" />
          </div>
        </Button>
      </PopoverTrigger>
      <PopoverContent className="w-[min(280px,calc(100vw-2rem))] p-0" align="start">
        <Command>
          <CommandInput placeholder={searchPlaceholder} />
          <CommandList className="max-h-[280px] scrollbar-thin">
            <CommandEmpty>{emptyText}</CommandEmpty>
            <CommandGroup>
              {options.map((option) => {
                const isSelected = selected.includes(option);
                return (
                  <CommandItem
                    key={option}
                    value={option}
                    onSelect={() => toggle(option)}
                    className="cursor-pointer gap-2 transition-colors"
                  >
                    <div
                      className={cn(
                        "flex h-4 w-4 shrink-0 items-center justify-center rounded-sm border border-primary transition-colors",
                        isSelected
                          ? "bg-primary text-primary-foreground"
                          : "opacity-50"
                      )}
                    >
                      {isSelected && <Check className="h-3 w-3" />}
                    </div>
                    <span className="min-w-0 break-words text-sm">{option}</span>
                  </CommandItem>
                );
              })}
            </CommandGroup>
          </CommandList>
          {selected.length > 0 && (
            <div className="flex items-center justify-between border-t border-border px-3 py-2">
              <span className="text-xs text-muted-foreground">
                {selected.length} selected
              </span>
              <button
                type="button"
                onClick={() => onChange([])}
                className="text-xs font-medium text-primary hover:underline"
              >
                Clear
              </button>
            </div>
          )}
        </Command>
      </PopoverContent>
    </Popover>
    {selected.length > 0 && <button type="button" disabled={disabled} onClick={clearAll} aria-label={"Clear "+(ariaLabel ?? placeholder)} className="absolute right-7 top-1/2 -translate-y-1/2 rounded-full p-1 text-muted-foreground hover:bg-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-50"><X className="h-3.5 w-3.5" aria-hidden="true"/></button>}
    </div>
  );
}
