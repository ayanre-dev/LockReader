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
        return `html { writing-mode: ${vertical ? "vertical-rl" : "horizontal-tb"}; }
        body { margin: 0; color: #171717; background: #fff; font: ${size}px/1.8 serif; }
        p { margin: 0 0 .85em 0; }
        figure { margin: 0; break-inside: avoid; }
        ruby { ruby-position: over; }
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
            messages.reader.postMessage({ type: "page", page, total });
        }
    }

    function acknowledge() {
        messages.reader.postMessage({ type: "position", position: current });
        reportPage();
    }

    function section(index, style) {
        let url;
        return {
            async load() {
                let html;
                try {
                    html = await messages.chapter.postMessage(index);
                } catch (error) {
                    chapterFailure = error;
                    throw error;
                }
                const document = `<!doctype html><html lang="ja"><head><meta charset="utf-8">
                    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
                    <style>${style}</style></head><body>${html}</body></html>`;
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

    async function build(location) {
        if (paginator) {
            if (paginator.getContents().length) paginator.destroy();
            paginator.remove();
        }
        const style = settings();
        paginator = document.createElement("foliate-paginator");
        paginator.setAttribute("flow", "paginated");
        paginator.setAttribute("max-column-count", "1");
        paginator.setAttribute("margin", "16px");
        paginator.setAttribute("gap", "6%");
        paginator.addEventListener("relocate", afterRelocation);
        paginator.open({
            dir: configuration.vertical ? "rtl" : "ltr",
            sections: configuration.chapters.map((_, index) => section(index, style))
        });
        document.getElementById("reader").append(paginator);
        await goTo(location);
    }

    globalThis.LockReader = {
        open: (options, saved) => serial(async () => {
            configuration = options;
            await build(saved ?? position(options.chapters[0]));
        }),
        jump: (chapterID, blockIndex) => serial(() => goTo(position(chapterID, { blockIndex }))),
        page: forward => serial(() => forward ? paginator.next() : paginator.prev()),
        layout: (vertical, fontSize) => serial(async () => {
            configuration.vertical = vertical;
            configuration.fontSize = fontSize;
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
        paragraphMetrics() {
            const doc = paginator.getContents()[0].doc;
            const vertical = doc.defaultView.getComputedStyle(doc.body).writingMode === "vertical-rl";
            const paragraphs = Array.from(doc.querySelectorAll("p")).filter(p => p.firstChild?.data?.startsWith("??"));
            return [paragraphs[0], paragraphs[12], paragraphs[25]].map(paragraph => {
                const range = doc.createRange();
                range.setStart(paragraph.firstChild, 0);
                range.setEnd(paragraph.firstChild, 2);
                const rect = range.getBoundingClientRect();
                return [parseFloat(doc.defaultView.getComputedStyle(paragraph).fontSize),
                        (vertical ? rect.height : rect.width) / 2];
            });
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
