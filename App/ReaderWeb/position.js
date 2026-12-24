(() => {
    const segmenter = new Intl.Segmenter("ja", { granularity: "grapheme" });
    const htmlWhitespace = /[ \t\n\r\f]/;
    const blockSelector = "[data-block]";

    // Map each collapsed UTF-16 code unit back to the original text nodes.
    function indexText(strings) {
        let text = "";
        const rawOffsets = [];
        let raw = 0;
        let space = null;
        for (const part of strings) {
            for (let i = 0; i < part.length; i++, raw++) {
                const char = part[i];
                if (htmlWhitespace.test(char)) {
                    if (text && space === null) space = raw;
                } else {
                    if (space !== null) {
                        text += " ";
                        rawOffsets.push(space);
                        space = null;
                    }
                    text += char;
                    rawOffsets.push(raw);
                }
            }
        }
        const starts = Array.from(segmenter.segment(text), segment => rawOffsets[segment.index]);
        return { text, starts, rawLength: raw };
    }

    function textNodes(block) {
        const walker = block.ownerDocument.createTreeWalker(block, NodeFilter.SHOW_TEXT, {
            acceptNode(node) {
                return node.parentElement?.closest("rt, rp")
                    ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
            }
        });
        const nodes = [];
        for (let node = walker.nextNode(); node; node = walker.nextNode()) nodes.push(node);
        return nodes;
    }

    function positionIn(range, doc) {
        if (!range) return null;
        const start = range.startContainer;
        const element = start.nodeType === Node.ELEMENT_NODE ? start : start.parentElement;
        const block = element?.closest(blockSelector)
            ?? Array.from(doc.querySelectorAll(blockSelector)).find(node => range.intersectsNode(node));
        if (!block) return null;
        const point = range.cloneRange();
        point.collapse(true);
        const nodes = textNodes(block);
        let offset = 0;
        for (const node of nodes) {
            if (node === start) {
                offset += point.startOffset;
                break;
            }
            if (point.comparePoint(node, node.length) >= 0) break;
            offset += node.length;
        }
        const { starts, rawLength } = indexText(nodes.map(node => node.data));
        const next = starts.findIndex(raw => raw > offset);
        const charOffset = offset >= rawLength ? starts.length : Math.max(0, next < 0 ? starts.length - 1 : next - 1);
        return { blockIndex: Number(block.dataset.block), charOffset };
    }

    function anchor(doc, position) {
        const block = doc.querySelector(`[data-block="${position.blockIndex}"]`);
        if (!block) return 0;
        const nodes = textNodes(block);
        const { starts, rawLength } = indexText(nodes.map(node => node.data));
        if (!starts.length) return block;
        let offset = starts[position.charOffset] ?? rawLength;
        const range = doc.createRange();
        for (const node of nodes) {
            if (offset < node.length || node === nodes.at(-1)) {
                range.setStart(node, Math.min(offset, node.length));
                range.collapse(true);
                return range;
            }
            offset -= node.length;
        }
        return block;
    }

    globalThis.LockReaderPosition = { indexText, positionIn, anchor };
})();
