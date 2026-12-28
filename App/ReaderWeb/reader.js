(() => {
    "use strict";

    const positions = globalThis.LockReaderPosition;
    const messages = window.webkit.messageHandlers;
    let paginator;
    let configuration;
    let current;
    let restoring = false;
    let chapterFailure = null;
    let queue = Promise.resolve();

    function serial(operation) {
        const result = queue.then(async () => {
            chapterFailure = null;
            const value = await operation();
            // Foliate logs some section-load errors and resolves its operation anyway.
            if (chapterFailure) throw chapterFailure;
            return value;
        });
        queue = result.catch(() => {});
        return result;
    }

    function settings() {
        const size = Number(configuration.fontSize);
        if (!Number.isFinite(size) || size < 14 || size > 36) throw new Error("Invalid font size");
        const vertical = configuration.vertical;
        const spacing = Number(configuration.spacing ?? 1.8);
        if (![1.4, 1.8, 2.2].includes(spacing)) throw new Error("Invalid spacing");
        const font = { Mincho: "serif", Gothic: "sans-serif", Rounded: "'Hiragino Maru Gothic ProN', sans-serif" }[configuration.font] ?? "serif";
        // The app supplies the chosen size; mobile WebKit must not inflate it per block.
        return `html {
            writing-mode: ${vertical ? "vertical-rl" : "horizontal-tb"};
            -webkit-text-size-adjust: none;
            text-size-adjust: none;
            ${paletteProperties()}
        }
        body { margin: 0; color: var(--lr-ink); background: var(--lr-paper); font: ${size}px/${spacing} ${font}; }
        a { color: var(--lr-ink); }
        ::selection { background: var(--lr-selection); color: var(--lr-selectedInk); }
        html { caret-color: var(--lr-ink); -webkit-tap-highlight-color: var(--lr-selection); }
        p { margin: 0 0 .85em 0; }
        figure { margin: 0; break-inside: avoid; }
        ruby { ruby-position: over; }
        .lr-emphasis { -webkit-text-emphasis: filled dot; text-emphasis: filled dot; }
        .lr-combine { text-combine-upright: all; }
        .lr-sideways { text-orientation: sideways; }
        img.lr-character { width: 1em; height: 1em; vertical-align: baseline; }
        body { -webkit-user-select: text; }
        rt { -webkit-user-select: none; }
        rt::before { content: attr(data-reading); }
        img { max-inline-size: 100%; max-block-size: 70vw; object-fit: contain; }
        ${vertical ? "p { margin: 0 0 0 .85em; } img { max-width: 65vw; max-height: 70vh; }" : ""}`;
    }

    function position(chapterID, coordinates = {}) {
        return { bookID: configuration.bookID, chapterID, blockIndex: 0, charOffset: 0, ...coordinates };
    }

    function reportPage() {
        const total = paginator.pages - 2; // Foliate includes two boundary pages.
        if (total > 0) {
            const page = Math.max(1, Math.min(total, paginator.page));
            messages.reader.postMessage({ type: "page", page, total, readerID: configuration.readerID });
        }
    }

    function acknowledge() {
        messages.reader.postMessage({ type: "position", position: current, readerID: configuration.readerID });
        reportPage();
    }

    const fallbackPalette = { paper: "#ffffff", ink: "#171717", selection: "#d6d6d6", selectedInk: "#171717" };

    function palette() {
        return Object.entries(fallbackPalette).map(([name, fallback]) => {
            const value = configuration.palette?.[name];
            return [`--lr-${name}`, /^#[0-9a-f]{6}$/i.test(value ?? "") ? value : fallback];
        });
    }

    function paletteProperties() {
        return palette().map(([name, value]) => `${name}: ${value};`).join(" ");
    }

    function paintPalette(doc) {
        for (const [name, value] of palette()) doc.documentElement.style.setProperty(name, value);
    }

    function section(index) {
        let url;
        return {
            async load() {
                let html;
                try {
                    html = await messages.chapter.postMessage({ index, readerID: configuration.readerID });
                } catch (error) {
                    chapterFailure = error;
                    throw error;
                }
                const document = `<!doctype html><html lang="ja"><head><meta charset="utf-8">
                    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
                    <style>${settings()}</style></head><body>${readingMarkup(html)}</body></html>`;
                url = URL.createObjectURL(new Blob([document], { type: "text/html;charset=utf-8" }));
                return url;
            },
            unload() {
                if (url) URL.revokeObjectURL(url);
                url = undefined;
            }
        };
    }

    function afterRelocation(event) {
        if (restoring || chapterFailure || event.target !== paginator) return;
        reportPage();
        const { index, range, reason } = event.detail;
        const chapterID = configuration.chapters[index];
        if (!chapterID) return;
        // Layout changes can emit anchor relocations long after restoration.
        if (chapterID === current.chapterID && (reason === "anchor" || reason === "selection")) return;
        const doc = paginator.getContents()[0]?.doc;
        const coordinates = doc && positions.positionIn(range, doc);
        if (!coordinates && chapterID === current.chapterID) return;
        current = position(chapterID, coordinates ?? {});
        acknowledge();
    }

    async function goTo(location) {
        const index = configuration.chapters.indexOf(location.chapterID);
        if (index < 0) throw new Error("Chapter unavailable");
        restoring = true;
        try {
            const target = { index, anchor: doc => positions.anchor(doc, location) };
            await paginator.goTo(target);
            if (chapterFailure) throw chapterFailure;
            const doc = paginator.getContents()[0]?.doc;
            if (!doc?.querySelector("[data-block]")) throw new Error("Chapter failed to render");
            await Promise.allSettled([
                doc.fonts.ready,
                ...Array.from(doc.images, image => image.decode())
            ]);
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            await paginator.goTo(target);
            current = location;
            acknowledge();
        } finally {
            restoring = false;
        }
    }

    function selectedText() {
        const doc = paginator?.getContents()[0]?.doc;
        const selection = doc?.getSelection();
        if (!selection || selection.isCollapsed) return "";
        const content = selection.getRangeAt(0).cloneContents();
        content.querySelectorAll("rt, rp").forEach(annotation => annotation.remove());
        content.querySelectorAll("br").forEach(line => line.replaceWith("\n"));
        content.querySelectorAll("[data-block]").forEach(block => block.append("\n"));
        return content.textContent.trim();
    }

    function readingMarkup(html) {
        const template = document.createElement("template");
        template.innerHTML = html;
        // Generated characters stay visible in the ruby layout and out of native
        // plain-text selections. The inert template contains sanitized markup.
        template.content.querySelectorAll("rt").forEach(annotation => {
            annotation.dataset.reading = annotation.textContent;
            annotation.textContent = "";
        });
        template.content.querySelectorAll("rp").forEach(fallback => fallback.remove());
        return template.innerHTML;
    }

    async function build(location) {
        if (paginator) {
            if (paginator.getContents().length) paginator.destroy();
            paginator.remove();
        }
        paintPalette(document);
        document.documentElement.style.background = "var(--lr-paper)";
        document.body.style.background = "var(--lr-paper)";
        paginator = document.createElement("foliate-paginator");
        paginator.setAttribute("flow", "paginated");
        paginator.setAttribute("max-column-count", "1");
        paginator.setAttribute("margin", "16px");
        paginator.setAttribute("gap", "6%");
        paginator.addEventListener("relocate", afterRelocation);
        paginator.open({
            dir: configuration.vertical ? "rtl" : "ltr",
            sections: configuration.chapters.map((_, index) => section(index))
        });
        document.getElementById("reader").append(paginator);
        await goTo(location);
    }

    globalThis.LockReader = {
        open: (options, saved) => serial(async () => {
            configuration = options;
            await build(saved ?? position(options.chapters[0]));
        }),
        jump: (chapterID, blockIndex, charOffset = 0) => serial(() => goTo(position(chapterID, { blockIndex, charOffset }))),
        page: forward => serial(() => forward ? paginator.next() : paginator.prev()),
        pageFromGesture: forward => serial(() => {
            const selection = paginator.getContents()[0]?.doc.getSelection();
            if (selection && !selection.isCollapsed) return;
            return forward ? paginator.next() : paginator.prev();
        }),
        selectedText,
        setPalette: next => serial(() => {
            configuration.palette = next;
            paintPalette(document);
            for (const frame of paginator?.getContents() ?? []) {
                if (frame.doc) paintPalette(frame.doc);
            }
        }),
        layout: options => serial(async () => {
            configuration = { ...configuration, ...options };
            await build(current);
        }),
        visibleCharacter(location) {
            const frame = paginator?.getContents()[0];
            if (!frame || configuration.chapters[frame.index] !== location.chapterID) return null;
            const doc = frame.doc;
            const first = positions.anchor(doc, location);
            const next = positions.anchor(doc, { ...location, charOffset: location.charOffset + 1 });
            const iframe = doc.defaultView.frameElement;
            if (!(first instanceof doc.defaultView.Range) || !(next instanceof doc.defaultView.Range) || !iframe) {
                return null;
            }
            first.setEnd(next.startContainer, next.startOffset);
            const bounds = iframe.getBoundingClientRect();
            const viewport = paginator.getBoundingClientRect();
            const visible = Array.from(first.getClientRects()).some(rect =>
                Math.max(rect.left + bounds.left, bounds.left, viewport.left, 0)
                    < Math.min(rect.right + bounds.left, bounds.right, viewport.right, innerWidth) &&
                Math.max(rect.top + bounds.top, bounds.top, viewport.top, 0)
                    < Math.min(rect.bottom + bounds.top, bounds.bottom, viewport.bottom, innerHeight)
            );
            return visible ? first.toString() || null : null;
        },
        inspect() {
            const doc = paginator?.getContents()[0]?.doc;
            return {
                writingMode: doc?.defaultView.getComputedStyle(doc.body).writingMode,
                pages: paginator?.pages,
                page: paginator?.page,
                rubies: doc?.querySelectorAll("ruby rt").length,
                imageLoaded: Array.from(doc?.images ?? []).some(image => image.naturalWidth > 0),
                badScript: doc?.documentElement.dataset.evil ?? null,
                frameCount: paginator?.getContents().length,
                position: current
            };
        }
    };
})();
