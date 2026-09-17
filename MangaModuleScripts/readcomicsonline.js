// readcomicsonline.ru sits behind an active Cloudflare "Verifying you are
// human" challenge. Hoshi's Moduli screen has a "Risolvi Cloudflare" button
// per module (shield icon) that opens a real WKWebView so a human can solve
// the challenge once. Plain fetch/fetchv2 (JavaScriptCore, no real
// browser/DOM) still couldn't get through afterward even presenting the
// resulting cf_clearance cookie and a matching User-Agent — Cloudflare's
// bot detection here also weighs network-level signals (TLS/HTTP
// fingerprint) a plain URLSession request can't replicate no matter how
// correct its headers look. rcoFetch's real fix is `pageFetch` — every
// request goes out through a real, hidden WKWebView's own JS `fetch()`
// instead (see MangaWebViewFetch.swift), genuinely indistinguishable from
// the user's own browsing, sharing the same cookie jar the visible solver
// used. fetchv2/fetch are kept only as a fallback for whenever pageFetch
// isn't available (e.g. running against an older build of the app).
//
// Search/chapters/pages verified against real archived HTML (Wayback
// Machine snapshots of readcomicsonline.ru, since the live site itself
// can't be fetched plainly to check) rather than guessed — a batman-2016
// issue page and its chapter list, and the site's own jquery.autocomplete
// search config (serviceUrl: "/search", onSelect building
// "/comic/" + suggestion.data). The search endpoint's exact response shape
// is inferred from that plugin's own defaults ({suggestions: [{value,
// data}]}), not seen directly.

async function rcoFetch(url, options = { headers: {}, method: "GET", body: null, encoding: "utf-8" }) {
    if (typeof pageFetch === "function") {
        try {
            const response = await pageFetch(url, options.headers ?? {}, options.method ?? "GET", options.body ?? null);
            if (response && typeof response.status === "number" && response.status !== 0) {
                return response;
            }
            if (response && typeof response.error === "string" && response.error.indexOf("DEBUG") !== -1) {
                // A specific, actionable diagnostic from pageFetch itself
                // (e.g. the hidden WebView is still stuck on Cloudflare's
                // own challenge page) — surfaced as-is below instead of
                // masking it behind a second, likely-also-failing fetchv2
                // attempt.
                return response;
            }
        } catch (e) {
            // Falls through to fetchv2/fetch below.
        }
    }
    try {
        return await fetchv2(url, options.headers ?? {}, options.method ?? "GET", options.body ?? null, true, options.encoding ?? "utf-8");
    } catch (e) {
        try {
            return await fetch(url, options);
        } catch (error) {
            return null;
        }
    }
}

// A search failure pushes one pseudo-result whose title starts with
// "⚠️ DEBUG" instead of just returning [] — console.log never reaches
// an installed build, and GingaDetailView's own diagnostic line (see
// its searchModules()) shows this title verbatim when present, which
// is the only way to tell "the request/parsing broke" apart from "the
// site genuinely has 0 matches" without a device attached.
async function searchResults(keyword) {
    const baseUrl = "https://readcomicsonline.ru";
    const results = [];

    try {
        const response = await rcoFetch(`${baseUrl}/search?query=${encodeURIComponent(keyword)}`);
        if (!response) {
            results.push({ title: "⚠️ DEBUG: fetch/fetchv2 non ha restituito risposta", image: "", href: "" });
            return JSON.stringify(results);
        }
        if (response.error) {
            const message = String(response.error);
            results.push({
                title: message.indexOf("DEBUG") !== -1 ? message : `⚠️ DEBUG: ${message}`,
                image: "",
                href: "",
            });
            return JSON.stringify(results);
        }

        const status = response.status ?? "?";
        const text = await response.text();

        let json;
        try {
            json = JSON.parse(text);
        } catch (parseError) {
            results.push({
                title: `⚠️ DEBUG: risposta non-JSON (status ${status}): ${text.slice(0, 150).replace(/\s+/g, " ")}`,
                image: "",
                href: "",
            });
            return JSON.stringify(results);
        }

        const suggestions = json.suggestions || [];
        if (suggestions.length === 0) {
            results.push({
                title: `⚠️ DEBUG: JSON valido (status ${status}), 0 suggestions. Chiavi ricevute: ${Object.keys(json).join(", ") || "nessuna"}`,
                image: "",
                href: "",
            });
            return JSON.stringify(results);
        }

        for (const s of suggestions) {
            if (!s.data) continue;
            results.push({
                title: s.value || s.data,
                image: "",
                href: `${baseUrl}/comic/${s.data}`,
            });
        }

        return JSON.stringify(results);
    } catch (error) {
        results.push({ title: `⚠️ DEBUG: eccezione — ${String(error)}`, image: "", href: "" });
        return JSON.stringify(results);
    }
}

async function extractChapters(url) {
    const chapters = [];

    try {
        const response = await rcoFetch(url);
        const html = await response.text();

        // <li class="volume-0"><h5 class="chapter-title-rtl">
        //   <a href="URL">Title #N</a></h5>
        //   <div class="action"><div class="date-chapter-title-rtl">DATE</div></div>
        // </li>
        // Only numeric issues (#12, #12.5) are kept — specials like
        // "#Annual 2022" have no chapter number this app can sort by.
        const itemRegex = /<a href="([^"]+)">[^<]*#([\d.]+)<\/a>[\s\S]*?class="date-chapter-title-rtl">\s*([^<]+?)\s*<\/div>/g;
        let match;
        while ((match = itemRegex.exec(html)) !== null) {
            chapters.push({
                href: match[1],
                number: parseFloat(match[2]),
                date: match[3].trim(),
            });
        }

        return JSON.stringify(chapters);
    } catch (error) {
        console.log("Chapters error:", error);
        return JSON.stringify([]);
    }
}

async function extractPages(url) {
    const pages = [];

    try {
        const response = await rcoFetch(url);
        const html = await response.text();

        // Every reader page image carries class="img-responsive" (the very
        // first one also "scan-page", with the real URL directly in src);
        // every one after that is lazy-loaded — a data: placeholder in src,
        // the real URL in data-src instead.
        const tagRegex = /<img class="img-responsive[^>]*>/g;
        let tagMatch;
        while ((tagMatch = tagRegex.exec(html)) !== null) {
            const tag = tagMatch[0];
            const dataSrcMatch = tag.match(/data-src="\s*([^"]+?)\s*"/);
            if (dataSrcMatch) {
                pages.push(dataSrcMatch[1]);
                continue;
            }
            const srcMatch = tag.match(/\ssrc="\s*([^"]+?)\s*"/);
            if (srcMatch && !srcMatch[1].startsWith("data:")) {
                pages.push(srcMatch[1]);
            }
        }

        return JSON.stringify(pages);
    } catch (error) {
        console.log("Pages error:", error);
        return JSON.stringify([]);
    }
}
