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
        // The app supplies the chosen size; mobile WebKit must not inflate it per block.
        return `html {
            writing-mode: ${vertical ? "vertical-rl" : "horizontal-tb"};
            -webkit-text-size-adjust: none;
            text-size-adjust: none;
        }
        body { margin: 0; color: #171717; background: #fff; font: ${size}px/1.8 serif; }
        p { margin: 0 0 .85em 0; }
        figure { margin: 0; break-inside: avoid; }
        ruby { ruby-position: over; }
        body { -webkit-user-select: text; }
        rt, rp { -webkit-user-select: none; }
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

    function selectionActive(doc) {
        const selection = doc.getSelection();
        return selection && !selection.isCollapsed;
    }

    function copySelection(event, doc) {
        const selection = doc.getSelection();
        if (!selection || selection.isCollapsed || !event.clipboardData) return;
        const range = selection.getRangeAt(0);
        const ancestor = range.commonAncestorContainer;
        const element = ancestor.nodeType === Node.ELEMENT_NODE ? ancestor : ancestor.parentElement;
        const content = range.cloneContents();
        content.querySelectorAll("rt, rp").forEach(annotation => annotation.remove());
        content.querySelectorAll("br").forEach(line => line.replaceWith("\n"));
        content.querySelectorAll("[data-block]").forEach(block => block.append("\n"));
        const text = element?.closest("rt, rp") ? "" : content.textContent.trim();
        event.clipboardData.setData("text/plain", text);
        event.preventDefault();
    }

    function installInput(doc, owner) {
        let touch;
        doc.addEventListener("copy", event => copySelection(event, doc));
        doc.addEventListener("selectionchange", () => {
            if (touch && selectionActive(doc)) touch.selecting = true;
        });
        doc.addEventListener("touchstart", event => {
            const point = event.touches[0];
            touch = event.touches.length === 1 ? {
                id: point.identifier, x: point.clientX, y: point.clientY,
                started: event.timeStamp, selecting: selectionActive(doc)
            } : null;
        }, { passive: true });
        doc.addEventListener("touchcancel", () => { touch = null; });
        doc.addEventListener("touchmove", event => {
            if (!touch || touch.selecting || selectionActive(doc) || event.touches.length !== 1) return;
            const point = event.touches[0];
            const horizontal = Math.abs(point.clientX - touch.x);
            const vertical = Math.abs(point.clientY - touch.y);
            if (event.timeStamp - touch.started < 380 && horizontal >= 20 && horizontal > vertical) {
                touch.swiping = true;
            }
            if (touch.swiping && event.cancelable) event.preventDefault();
        }, { passive: false });
        doc.addEventListener("touchend", event => {
            const start = touch;
            touch = null;
            if (owner !== paginator || restoring || !start || start.selecting || selectionActive(doc)
                || (!start.swiping && event.timeStamp - start.started >= 380)) return;
            const point = Array.from(event.changedTouches).find(point => point.identifier === start.id);
            if (!point) return;
            const x = point.clientX - start.x;
            const y = point.clientY - start.y;
            let forward;
            if (Math.abs(x) >= 32 && Math.abs(x) > Math.abs(y)) {
                forward = configuration.vertical ? x > 0 : x < 0;
            } else if (Math.hypot(x, y) < 12) {
                // The chapter iframe spans several pages. Measure relative to the visible reader.
                const frame = doc.defaultView.frameElement.getBoundingClientRect();
                const viewport = owner.getBoundingClientRect();
                const fraction = (point.clientX + frame.left - viewport.left) / viewport.width;
                if (fraction >= 0.33 && fraction <= 0.67) return;
                forward = configuration.vertical ? fraction < 0.33 : fraction > 0.67;
            } else {
                return;
            }
            if (event.cancelable) event.preventDefault();
            LockReader.page(forward).catch(() => {
                messages.reader.postMessage({ type: "pageFailure" });
            });
        }, { passive: false });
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
        paginator.addEventListener("load", ({ target, detail }) => installInput(detail.doc, target));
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
