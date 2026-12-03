"use client";

import QRCode from "qrcode";
import { MAX_BULK_CERTIFICATES } from "@/lib/certificate-batch";
import type { CertificateElement, CertificateTemplateSettings, Signatory } from "@/lib/types";
import { effectiveSignatureOffset, signatoryLayout, signatureInkBounds, signatureInkPlacement } from "@/lib/signature-layout";

export interface CertificateData {
  firstName: string;
  lastName: string;
  parish: string;
  ministries: string[];
  uid: string;
  liturgicalYear: string;
  verifyUrl: string;
  selectedMinistry?: string | null;
  reprintSuffix?: string;
}

export const DYNAMIC_SIGNATORY_SLOT = "__dynamic_ministry_signatory__";


/** A dynamic template slot resolves by certificate ministry, not by saved person ID. */
export function resolveCertificateSignatory(
  signatoryId: string | undefined,
  signatories: Signatory[],
  selectedMinistry?: string | null
): Signatory | null {
  const normalized = selectedMinistry?.trim().toLowerCase();
  const resolveDynamic = (): Signatory | null => {
    if (!normalized) return null;
    const matches = signatories.filter(
      (item) => item.is_active &&
        item.display_type === "dynamic" &&
        item.ministry?.trim().toLowerCase() === normalized
    );
    // Multiple assignments are ambiguous: never pick an arbitrary signature.
    return matches.length === 1 ? matches[0] : null;
  };

  if (signatoryId === DYNAMIC_SIGNATORY_SLOT) {
    return resolveDynamic();
  }

  // Existing saved signatory elements remain compatible.
  const anchor = signatories.find((item) => item.id === signatoryId);
  if (!anchor || !anchor.is_active) return null;
  return anchor.display_type === "dynamic" ? resolveDynamic() : anchor;
}


/** Wait for the stylesheets' actual font faces before measuring or exporting text. */
export async function ensureFontsLoaded(settings: CertificateTemplateSettings): Promise<void> {
  if (typeof document === "undefined" || !document.fonts) return;
  for (const font of [
    { url: settings.recipient_font_url, name: settings.recipient_font_name, role: "recipient" },
    { url: settings.signatory_font_url, name: settings.signatory_font_name, role: "signatory" },
  ]) {
    if (!font.url || !font.name) continue;
    try {
      let alreadyLoaded = false;
      document.fonts.forEach((face) => {
        if (face.family.replace(/["']/g, "") === font.name && face.status === "loaded") alreadyLoaded = true;
      });
      if (!alreadyLoaded) {
        const customFont = new FontFace(font.name, `url("${font.url}")`);
        await customFont.load();
        document.fonts.add(customFont);
      }
    } catch {
      throw new Error(`The uploaded ${font.role} font could not be loaded. PDF generation was stopped to preserve the intended typography.`);
    }
  }
  const stacks = new Set<string>([
    settings.font_family || "Georgia, serif",
    settings.signatory_font_family || "Georgia, serif",
    settings.signatory_title_font_family || "Georgia, serif",
    ...(settings.elements ?? []).map((element) => element.font_family || settings.font_family || "Georgia, serif"),
  ]);
  await Promise.all(Array.from(stacks).map(async (family) => {
    try {
      // Load regular and bold faces used by the canvas renderer.
      await Promise.all([
        document.fonts.load(`16px ${family}`),
        document.fonts.load(`bold 16px ${family}`),
      ]);
    } catch {
      // Unavailable font faces fall back to the corresponding system font stack.
    }
  }));
}

function drawDefaultBackground(ctx: CanvasRenderingContext2D, canvasW: number, canvasH: number) {
  const grad = ctx.createLinearGradient(0, 0, 0, canvasH);
  grad.addColorStop(0, "#fff5f6");
  grad.addColorStop(1, "#ffe8eb");
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, canvasW, canvasH);
  ctx.strokeStyle = "#b8071a";
  ctx.lineWidth = 3;
  ctx.strokeRect(20, 20, canvasW - 40, canvasH - 40);
  ctx.strokeStyle = "#e85461";
  ctx.lineWidth = 1;
  ctx.strokeRect(28, 28, canvasW - 56, canvasH - 56);
}

function drawWrappedText(
  ctx: CanvasRenderingContext2D,
  text: string,
  width: number,
  height: number,
  alignment: "left" | "center" | "right" | "justify",
  fontSize: number
) {
  const maxWidth = Math.max(1, width);
  const maxHeight = Math.max(1, height);
  const lineHeight = Math.max(1, fontSize * 1.2);

  const words = text.trim().split(/\s+/);
  const lines: string[] = [];
  let currentLine = "";

  for (const word of words) {
    const testLine = currentLine
      ? `${currentLine} ${word}`
      : word;

    if (ctx.measureText(testLine).width <= maxWidth) {
      currentLine = testLine;
      continue;
    }

    if (currentLine) {
      lines.push(currentLine);
    }

    if (ctx.measureText(word).width > maxWidth) {
      let chunk = "";

      for (const character of word) {
        const testChunk = chunk + character;

        if (
          chunk &&
          ctx.measureText(testChunk).width > maxWidth
        ) {
          lines.push(chunk);
          chunk = character;
        } else {
          chunk = testChunk;
        }
      }

      currentLine = chunk;
    } else {
      currentLine = word;
    }
  }

  if (currentLine) {
    lines.push(currentLine);
  }

  if (!lines.length) return;

  const maxLines = Math.max(
    1,
    Math.floor(maxHeight / lineHeight)
  );

  const visibleLines = lines.slice(0, maxLines);
  const totalHeight = visibleLines.length * lineHeight;
  const startY = -totalHeight / 2 + lineHeight / 2;

  for (let index = 0; index < visibleLines.length; index++) {
    const line = visibleLines[index];
    const y = startY + index * lineHeight;
    const isLastLine = index === visibleLines.length - 1;

    if (alignment === "justify" && !isLastLine) {
      const parts = line.split(" ");

      if (parts.length > 1) {
        const wordsWidth = parts.reduce(
          (total, part) => total + ctx.measureText(part).width,
          0
        );

        const gap =
          (maxWidth - wordsWidth) /
          (parts.length - 1);

        let x = -maxWidth / 2;

        ctx.textAlign = "left";

        for (const part of parts) {
          ctx.fillText(part, x, y);
          x += ctx.measureText(part).width + gap;
        }

        continue;
      }
    }

    if (alignment === "left") {
      ctx.textAlign = "left";
      ctx.fillText(line, -maxWidth / 2, y);
    } else if (alignment === "right") {
      ctx.textAlign = "right";
      ctx.fillText(line, maxWidth / 2, y);
    } else {
      ctx.textAlign = "center";
      ctx.fillText(line, 0, y);
    }
  }
}

/**
 * Draw member names without stretching glyphs: prefer a readable single line,
 * then wrap into up to three centered/aligned lines when necessary.
 */
function drawAdaptiveMemberName(
  ctx: CanvasRenderingContext2D, text: string, width: number, height: number,
  alignment: "left" | "center" | "right" | "justify",
  fontFamily: string, fontSize: number, fontWeight: string, fontStyle: string, color: string, fontVariant = "normal"
) {
  const value = text.trim().replace(/\s+/g, " ");
  if (!value) return;
  const maxWidth = Math.max(1, width);
  const maxHeight = Math.max(1, height);
  const initialSize = Math.max(8, fontSize);
  const minSize = 8;
  const lineHeightFor = (size: number) => size * 1.2;
  const fontFor = (size: number) => `${fontStyle} ${fontVariant} ${fontWeight} ${size}px ${fontFamily}`;

  const wrapLines = (valueToWrap: string): string[] => {
    const lines: string[] = [];
    let current = "";
    for (const word of valueToWrap.split(" ")) {
      const candidate = current ? `${current} ${word}` : word;
      if (ctx.measureText(candidate).width <= maxWidth) { current = candidate; continue; }
      if (current) lines.push(current);
      current = "";
      let chunk = "";
      for (const character of word) {
        const next = chunk + character;
        if (chunk && ctx.measureText(next).width > maxWidth) { lines.push(chunk); chunk = character; }
        else chunk = next;
      }
      current = chunk;
    }
    if (current) lines.push(current);
    return lines;
  };

  ctx.fillStyle = color;
  ctx.textBaseline = "middle";
  // Prefer a single line and reduce the font by no more than 28% first.
  const singleLineFloor = Math.max(minSize, initialSize * 0.72);
  for (let size = initialSize; size >= singleLineFloor; size -= 0.5) {
    ctx.font = fontFor(size);
    if (ctx.measureText(value).width <= maxWidth && lineHeightFor(size) <= maxHeight) {
      ctx.textAlign = alignment === "justify" ? "center" : alignment;
      const x = alignment === "left" ? -maxWidth / 2 : alignment === "right" ? maxWidth / 2 : 0;
      ctx.fillText(value, x, 0);
      return;
    }
  }

  // Otherwise, use the largest size that fits the full name in up to three lines.
  for (let size = initialSize; size >= minSize; size -= 0.5) {
    ctx.font = fontFor(size);
    const lines = wrapLines(value);
    const maxLines = Math.min(3, Math.floor(maxHeight / lineHeightFor(size)));
    if (maxLines < 1 || lines.length > maxLines || lines.some(line => ctx.measureText(line).width > maxWidth)) continue;
    const lineHeight = lineHeightFor(size);
    const startY = -((lines.length - 1) * lineHeight) / 2;
    ctx.textAlign = alignment === "justify" ? "center" : alignment;
    for (let index = 0; index < lines.length; index++) {
      const x = alignment === "left" ? -maxWidth / 2 : alignment === "right" ? maxWidth / 2 : 0;
      ctx.fillText(lines[index], x, startY + index * lineHeight);
    }
    return;
  }

  // A certificate must never silently omit part of a recipient's legal name.
  throw new Error("Recipient name does not fit the template. Increase the name element width or height.");

}


/** The draggable designer and export share the identical recipient layout. */
function drawRecipientName(ctx: CanvasRenderingContext2D, value: string, element: CertificateElement, settings: CertificateTemplateSettings) {
  const textCase = element.text_case ?? settings.recipient_text_case ?? "normal";
  drawAdaptiveMemberName(
    ctx, textCase === "uppercase" ? value.toLocaleUpperCase() : value,
    element.width, element.height, element.text_align ?? "center",
    element.font_family || settings.recipient_font_family || settings.font_family || "Georgia, serif",
    element.font_size ?? settings.recipient_font_size ?? 14,
    element.font_weight ?? settings.recipient_font_weight ?? "normal",
    element.font_style ?? "normal", element.color || settings.recipient_font_color || "#0f172a",
    textCase === "small-caps" ? "small-caps" : "normal"
  );
}

export async function renderRecipientNamePreview(canvas: HTMLCanvasElement, value: string, element: CertificateElement, settings: CertificateTemplateSettings) {
  await ensureFontsLoaded(settings);
  const scale = 2;
  canvas.width = Math.max(1, Math.round(element.width * scale));
  canvas.height = Math.max(1, Math.round(element.height * scale));
  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error("Recipient name preview is unavailable.");
  ctx.setTransform(scale, 0, 0, scale, canvas.width / 2, canvas.height / 2);
  drawRecipientName(ctx, value, element, settings);
}

export function getCertificatePageGeometry(settings: CertificateTemplateSettings) {
  const paperSize = settings.paper_size === "letter" ? "letter" : "a4";
  const orientation = settings.orientation === "landscape" ? "landscape" : "portrait";
  const portraitWidth = paperSize === "a4" ? 210 : 215.9;
  const portraitHeight = paperSize === "a4" ? 297 : 279.4;
  const pageW = orientation === "portrait" ? portraitWidth : portraitHeight;
  const pageH = orientation === "portrait" ? portraitHeight : portraitWidth;
  const canvasW = settings.canvas_width || 600;
  const canvasH = settings.canvas_height || 850;
  const ratio = Math.min(pageW / canvasW, pageH / canvasH);
  const width = canvasW * ratio, height = canvasH * ratio;
  return { paperSize, orientation, pageW, pageH, width, height,
    x: (pageW - width) / 2, y: (pageH - height) / 2,
    scale: ratio / 25.4 * 300 } as const;
}

/** Use the selected physical page, not a hard-coded Letter portrait sheet. */
export async function printCertificateCanvas(printWindow: Window, canvas: HTMLCanvasElement, settings: CertificateTemplateSettings, title: string) {
  const { pageW, pageH } = getCertificatePageGeometry(settings);
  const doc = printWindow.document;
  doc.open();
  doc.write("<!doctype html><html><head><meta charset='utf-8'></head><body></body></html>");
  doc.close();
  doc.title = title;
  const style = doc.createElement("style");
  style.textContent = `@page { size: ${pageW}mm ${pageH}mm; margin: 0; }
    html,body { width: ${pageW}mm; height: ${pageH}mm; margin: 0; padding: 0; background: white; overflow: hidden; }
    body { display: flex; align-items: center; justify-content: center; height: calc(${pageH}mm - 0.5px); }
    img { display: block; width: 100%; height: 100%; object-fit: contain; }
    * { print-color-adjust: exact; -webkit-print-color-adjust: exact; }`;
  doc.head.appendChild(style);
  const image = doc.createElement("img");
  image.alt = "Official certificate";
  image.src = canvas.toDataURL("image/png");
  doc.body.appendChild(image);
  await image.decode();
  printWindow.focus();
  printWindow.print();
}


/**
 * Reuse decoded certificate artwork between drawer thumbnails and full-size
 * previews. Keep a short TTL and small cache to limit signed-URL retention.
 * Failed assets never turn into synthetic/partial certificate artwork.
 */
const certificateImageCache = new Map<
  string, { expiresAt: number; promise: Promise<HTMLImageElement | null> }
>();

async function loadCertificateImage(url: string): Promise<HTMLImageElement | null> {
  const cached = certificateImageCache.get(url);
  if (cached && cached.expiresAt > Date.now()) return cached.promise;
  certificateImageCache.delete(url);
  const promise = (async (): Promise<HTMLImageElement | null> => {
    try {
      const response = await fetch(url);
      if (!response.ok) return null;
      const blob = await response.blob();
      const dataUrl = await new Promise<string>((resolve, reject) => {
        const reader = new FileReader();
        reader.onloadend = () => resolve(reader.result as string);
        reader.onerror = reject;
        reader.readAsDataURL(blob);
      });
      const image = new Image();
      await new Promise<void>((resolve) => {
        image.onload = () => resolve();
        image.onerror = () => resolve();
        image.src = dataUrl;
      });
      return image.naturalWidth > 0 ? image : null;
    } catch {
      return null;
    }
  })();
  certificateImageCache.set(url, { expiresAt: Date.now() + 120_000, promise });
  while (certificateImageCache.size > 12) {
    const oldest = certificateImageCache.keys().next().value;
    if (!oldest) break;
    certificateImageCache.delete(oldest);
  }
  return promise;
}

export async function renderCertificate(
  canvas: HTMLCanvasElement,
  data: CertificateData,
  settings: CertificateTemplateSettings,
  signatories: Signatory[] = [],
  scale = 1,
  strictArtwork = false
): Promise<void> {
  await ensureFontsLoaded(settings);

  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error("Certificate canvas is unavailable.");
  const canvasW = settings.canvas_width || 600;
  const canvasH = settings.canvas_height || 850;
  canvas.width = Math.round(canvasW * scale);
  canvas.height = Math.round(canvasH * scale);
  ctx.setTransform(scale, 0, 0, scale, 0, 0);

  const fontFam = settings.font_family || "Georgia, serif";
  const selectedMinistry = data.selectedMinistry ?? null;
  const ministryDisplay = selectedMinistry ?? data.ministries.join(", ");
  const uidDisplay = data.reprintSuffix
    ? `${data.uid}${data.reprintSuffix}`
    : data.uid;

  const drawOverlay = async () => {
    const elements = [...(settings.elements ?? [])]
      .filter((element) => element.visible !== false)
      .sort((a, b) => (a.z_index ?? 0) - (b.z_index ?? 0));

    const loadImage = loadCertificateImage;

    const getTextValue = (
      element: CertificateTemplateSettings["elements"][number]
    ): string => {
      switch (element.type) {
        case "text":
          return element.text ?? "";

        case "member_name":
          return `${data.firstName} ${data.lastName}`;

        case "parish":
          return data.parish;

        case "ministry":
          return selectedMinistry ?? data.ministries.join(", ");

        case "liturgical_year":
          return `Liturgical Year ${data.liturgicalYear}`;

        case "uid":
          return `UID: ${uidDisplay}`;

        default:
          return "";
      }
    };

    for (const element of elements) {
      ctx.save();

      ctx.globalAlpha = element.opacity ?? 1;

      if (element.rotation) {
        ctx.translate(element.x, element.y);
        ctx.rotate((element.rotation * Math.PI) / 180);
      } else {
        ctx.translate(element.x, element.y);
      }

      switch (element.type) {
        case "text":
        case "member_name":
        case "parish":
        case "ministry":
        case "liturgical_year":
        case "uid": {
          const value = getTextValue(element);

          if (value) {
            const fontFamily =
              element.font_family ||
              settings.font_family ||
              "Georgia, serif";

            const fontSize = element.font_size ?? 14;
            const fontWeight = element.font_weight ?? "normal";
            const fontStyle = element.font_style ?? "normal";
            const textCase = element.text_case ?? (element.type === "member_name" ? settings.recipient_text_case : undefined) ?? "normal";
            const alignment = element.text_align ?? "center";

            ctx.font = `${fontStyle} ${textCase === "small-caps" ? "small-caps" : "normal"} ${fontWeight} ${fontSize}px ${fontFamily}`;
            ctx.fillStyle = element.color || "#0f172a";
            ctx.textBaseline = "middle";
            ctx.textAlign = alignment as CanvasTextAlign;

            if (element.type === "member_name") {
              drawRecipientName(ctx, value, element, settings);
            } else {
              drawWrappedText(
                ctx,
                textCase === "uppercase" ? value.toLocaleUpperCase() : value,
                element.width,
                element.height,
                alignment,
                fontSize
              );
            }
          }

          break;
        }

        case "qr": {
          try {
            const qrDataUrl = await QRCode.toDataURL(data.verifyUrl, {
              width: Math.max(1, Math.round(element.width * scale)),
              margin: 4,
              color: {
                dark: "#0f172a",
                light: "#ffffff",
              },
            });

            const qrImage = await loadImage(qrDataUrl);

            if (!qrImage) {
              throw new Error("Certificate QR code could not be rendered.");
            }

            ctx.fillStyle = "#ffffff";
            ctx.fillRect(
              -element.width / 2 - 4,
              -element.height / 2 - 4,
              element.width + 8,
              element.height + 8
            );

            ctx.imageSmoothingEnabled = false;
            ctx.drawImage(
              qrImage,
              -element.width / 2,
              -element.height / 2,
              element.width,
              element.height
            );
          } catch {
            if (strictArtwork) throw new Error("Certificate QR code could not be rendered. Export stopped.");
          }

          break;
        }

        case "image": {
          if (element.image_url) {
            const image = await loadImage(element.image_url);

            if (!image && strictArtwork) throw new Error("Certificate image could not be loaded. Export stopped.");
            if (image) {
              ctx.drawImage(
                image,
                -element.width / 2,
                -element.height / 2,
                element.width,
                element.height
              );
            }
          }

          break;
        }

        case "signatory": {
          const signatory = resolveCertificateSignatory(
            element.signatory_id, signatories, selectedMinistry
          );
          if (!signatory) {
            // Existing deleted/unassigned/inactive fixed anchors intentionally render
            // nothing. The bulk preview explicitly lists these legacy slots.
            // An intended dynamic ministry slot must resolve exactly once.
            const anchor = signatories.find(item => item.id === element.signatory_id);
            const expectsDynamic = element.signatory_id === DYNAMIC_SIGNATORY_SLOT ||
              (anchor?.is_active && anchor.display_type === "dynamic");
            if (strictArtwork && expectsDynamic) throw new Error("A visible certificate signatory is missing, inactive, or ambiguous for the selected ministry. Check Certificate Studio.");
            break;
          }

          const width = Math.max(1, element.width - 16);
          const height = Math.max(1, element.height - 8);
          const nameSize = element.font_size ?? settings.signatory_font_size ?? 12;
          const titleSize = settings.signatory_title_font_size ?? Math.max(8, nameSize - 2);
          const fontFamily = element.font_family || settings.signatory_font_family || "Georgia, serif";
          const textCase = element.text_case ?? settings.signatory_text_case ?? "normal";
          const transformText = (value: string) => textCase === "uppercase" ? value.toLocaleUpperCase() : value;
          const fontVariant = textCase === "small-caps" ? "small-caps" : "normal";
          const titleFamily = settings.signatory_title_font_family || fontFamily;
          const titleCase = settings.signatory_title_text_case ?? "normal";
          const titleVariant = titleCase === "small-caps" ? "small-caps" : "normal";
          const titleText = titleCase === "uppercase" ? signatory.title.toLocaleUpperCase() : signatory.title;
          const alignment = element.text_align || "center";
          const textX = alignment === "left" ? -width / 2 :
            alignment === "right" ? width / 2 : 0;
          ctx.textAlign = alignment === "justify" ? "center" : alignment;
          ctx.textBaseline = "middle";

          // Use the same anchored name/title and slightly overlapping signature
          // positions as the draggable editor preview, regardless of image margins.
          const { nameY, titleY } = signatoryLayout(
            element.height, nameSize, titleSize, effectiveSignatureOffset(element)
          );

          if (signatory.signature_url) {
            const signature = await loadImage(signatory.signature_url);
            if (!signature && strictArtwork) throw new Error("Certificate signature image could not be loaded. Export stopped.");
            if (signature?.naturalWidth && signature.naturalHeight) {
              const crop = signatureInkBounds(signature);
              const ink = signatureInkPlacement(
                element.width, element.height, nameSize, titleSize,
                crop.width, crop.height, effectiveSignatureOffset(element),
                signatory.signature_layout
              );
              ctx.drawImage(
                signature, crop.x, crop.y, crop.width, crop.height,
                ink.left, ink.top, ink.width, ink.height
              );
            }
          }

          ctx.font = `${element.font_style || "normal"} ${fontVariant} ${element.font_weight || settings.signatory_font_weight || "bold"} ${nameSize}px ${fontFamily}`;
          ctx.fillStyle = element.color || settings.signatory_font_color || "#0f172a";
          ctx.fillText(transformText(signatory.name), textX, nameY, width);
          ctx.font = `normal ${titleVariant} ${settings.signatory_title_font_weight || "normal"} ${titleSize}px ${titleFamily}`;
          ctx.fillStyle = settings.signatory_title_color || "#71717a";
          ctx.fillText(titleText, textX, titleY, width);
          break;
        }
      }

      ctx.restore();
    }
  };
  // Background image shares the same short-lived decode cache as overlays.
  const templateUrl = settings.template_url;
  if (templateUrl) {
    const image = await loadCertificateImage(templateUrl);
    if (!image) throw new Error("Certificate background could not be loaded. Check storage access.");
    ctx.fillStyle = "#ffffff";
    ctx.fillRect(0, 0, canvasW, canvasH);
    const ratio = Math.min(canvasW / image.naturalWidth, canvasH / image.naturalHeight);
    const width = image.naturalWidth * ratio, height = image.naturalHeight * ratio;
    ctx.drawImage(image, (canvasW - width) / 2, (canvasH - height) / 2, width, height);
  } else {
    drawDefaultBackground(ctx, canvasW, canvasH);
  }

  await drawOverlay();
}

export function downloadCanvasAsPng(canvas: HTMLCanvasElement, filename: string) {
  const link = document.createElement("a");
  link.download = filename;
  link.href = canvas.toDataURL("image/png");
  link.click();
}


/** Print-ready PDF honoring the saved paper size and orientation. */
export async function downloadCertificateAsPdf(
  data: CertificateData,
  settings: CertificateTemplateSettings,
  signatories: Signatory[],
  filename: string
): Promise<void> {
  const { jsPDF } = await import("jspdf");
  const canvas = document.createElement("canvas");
  const { paperSize, orientation, x, y, width, height, scale } = getCertificatePageGeometry(settings);
  await renderCertificate(canvas, data, settings, signatories, scale);
  const pdf = new jsPDF({ orientation, unit: "mm", format: paperSize, compress: true });
  const imageData = canvas.toDataURL("image/jpeg", 0.96);
  pdf.addImage(imageData, "JPEG", x, y, width, height);
  pdf.save(filename.replace(/\.(png|jpg|jpeg)$/i, ".pdf"));
}


/**
 * Print a selected group of ministry certificates in a single PDF.
 * Each page uses the identical Certificate Studio renderer, paper size,
 * orientation, scaling and JPEG quality as the existing single PDF export.
 * This admin export is read-only and does not allocate public issuance numbers.
 */
export async function downloadCertificateBatchAsPdf(
  certificates: readonly CertificateData[],
  settings: CertificateTemplateSettings,
  signatories: Signatory[],
  filename: string,
  onProgress?: (completed: number, total: number) => void
): Promise<void> {
  if (certificates.length === 0 || certificates.length > MAX_BULK_CERTIFICATES) {
    throw new Error("Select between 1 and " + MAX_BULK_CERTIFICATES + " eligible ministry certificates per PDF.");
  }

  const { jsPDF } = await import("jspdf");
  const canvas = document.createElement("canvas");
  const { paperSize, orientation, x, y, width, height, scale } = getCertificatePageGeometry(settings);
  const pdf = new jsPDF({ orientation, unit: "mm", format: paperSize, compress: true });

  // Sequential rendering reuses a single canvas rather than retaining a canvas
  // per member. A failed render aborts without saving an incomplete PDF.
  try {
    for (let index = 0; index < certificates.length; index++) {
      await renderCertificate(canvas, certificates[index], settings, signatories, scale, true);
      const jpeg = await new Promise<Blob>((resolve, reject) => {
        canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error("Certificate image encoding failed.")), "image/jpeg", 0.96);
      });
      if (index > 0) pdf.addPage(paperSize, orientation);
      // Binary JPEG avoids a large base64 string per rendered page.
      pdf.addImage(new Uint8Array(await jpeg.arrayBuffer()), "JPEG", x, y, width, height, "certificate-" + index);
      onProgress?.(index + 1, certificates.length);
      // Yield to the browser so progress can paint between expensive pages.
      await new Promise<void>(resolve => setTimeout(resolve, 0));
    }

    pdf.save(filename.replace(/\.(png|jpg|jpeg)$/i, ".pdf"));
  } finally {
    canvas.width = 0;
    canvas.height = 0;
  }
}
