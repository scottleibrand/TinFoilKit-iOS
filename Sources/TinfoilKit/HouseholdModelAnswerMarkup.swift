enum HouseholdModelAnswerMarkup {
    static let html = """
        <div id="household-model-answer" hidden>
        <h2>Ask the host’s offline model</h2>
        <p>Your question goes to the host phone. Its offline model uses the public references and books you can access in this share.</p>
        <form method="post" autocomplete="off">
        <label for="host-answer-question">Question for the host’s model</label>
        <input id="host-answer-question" maxlength="240" aria-describedby="host-answer-status" required>
        <button type="submit">Send question</button>
        <button type="button" id="host-answer-stop" hidden>Stop waiting</button>
        </form>
        <p id="host-answer-status" role="status"></p>
        <div id="host-answer-results" aria-live="polite"></div>
        </div>
        """

    static let script = #"""
        {
            const panel = document.querySelector("#household-model-answer");
            const form = panel.querySelector("form");
            const field = panel.querySelector("#host-answer-question");
            const submit = form.querySelector('button[type="submit"]');
            const stop = panel.querySelector("#host-answer-stop");
            const status = panel.querySelector("#host-answer-status");
            const results = panel.querySelector("#host-answer-results");
            let pending = null;

            function renderAnswer(payload) {
                if (typeof payload?.answer !== "string" || !payload.answer.trim() || !Array.isArray(payload.citations)) {
                    return false;
                }
                const sources = new Map();
                for (const source of payload.citations) {
                    if (!Number.isSafeInteger(source?.number) || source.number < 1 || typeof source.title !== "string"
                        || (source.anchor == null) === (source.bookPath == null)) {
                        continue;
                    }
                    if (typeof source.anchor === "string" && /^reference-[A-Za-z0-9_-]+$/.test(source.anchor)) {
                        const target = document.getElementById(source.anchor);
                        if (target?.hasAttribute("data-reference-passage")) {
                            sources.set(source.number, { source, href: "#" + target.id, target });
                        }
                    } else if (typeof source.bookPath === "string" && source.bookPath.length <= 96
                        && source.bookPath.endsWith(".html") && /^[a-z0-9-]+\.html$/.test(source.bookPath)) {
                        const id = source.bookID;
                        if ((id === "weather" || id === "offline-starter")
                            && document.querySelector('a[data-household-book="' + id + '"]')) {
                            const prefix = id === "weather" ? "" : "book-id=offline-starter&";
                            sources.set(source.number, { source, href: "/household?" + prefix + "book=" + source.bookPath });
                        }
                    }
                }

                let cited = false;
                const paragraphs = payload.answer.trim().split(/\n\s*\n/).map(text => {
                    const paragraph = document.createElement("p");
                    for (const part of text.split(/(\[[1-9][0-9]*\])/)) {
                        const match = /^\[([1-9][0-9]*)\]$/.exec(part);
                        const entry = match && sources.get(Number(match[1]));
                        if (!entry) {
                            paragraph.append(document.createTextNode(part));
                            continue;
                        }
                        const link = document.createElement("a");
                        link.href = entry.href;
                        link.textContent = part;
                        link.setAttribute("aria-label", "Source " + match[1] + " " + entry.source.title);
                        if (entry.target) {
                            link.addEventListener("click", () => {
                                const search = document.querySelector("#query");
                                if (search && entry.target.closest("section")?.hidden) {
                                    search.value = "";
                                    search.dispatchEvent(new Event("input"));
                                }
                            });
                        }
                        paragraph.append(link);
                        cited = true;
                    }
                    return paragraph;
                });
                if (cited) results.replaceChildren(...paragraphs);
                return cited;
            }

            field.addEventListener("input", () => {
                results.replaceChildren();
                status.textContent = "";
            });
            stop.addEventListener("click", () => pending?.abort());
            window.addEventListener("pagehide", () => {
                pending?.abort();
                field.value = "";
                results.replaceChildren();
            });
            form.addEventListener("submit", async event => {
                event.preventDefault();
                if (pending) return;
                const question = field.value.trim();
                if (!question || question.length > 240 || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(question)) {
                    status.textContent = "Enter a question of up to 240 characters on one line.";
                    return;
                }

                const request = new AbortController();
                pending = request;
                let timedOut = false;
                const deadline = setTimeout(() => {
                    timedOut = true;
                    request.abort();
                }, 60000);
                field.readOnly = true;
                submit.disabled = true;
                stop.hidden = false;
                results.replaceChildren();
                status.textContent = "Waiting for the host phone…";
                try {
                    const response = await fetch(location.pathname, {
                        method: "POST", mode: "same-origin", credentials: "same-origin",
                        redirect: "error", cache: "no-store", signal: request.signal,
                        headers: { "Content-Type": "application/json", "X-Tinfoil-Host-Answer": "1" },
                        body: JSON.stringify({ question })
                    });
                    const payload = await response.json().catch(() => null);
                    if (request.signal.aborted) throw new Error();
                    if (response.ok && renderAnswer(payload)) {
                        status.textContent = "Cited answer from the host phone";
                    } else if (typeof payload?.message === "string" && payload.message.trim()) {
                        status.textContent = payload.message.slice(0, 300);
                    } else if ([401, 403, 404].includes(response.status)) {
                        status.textContent = "The host’s model is unavailable. Check that your invitation is still active.";
                    } else {
                        status.textContent = "The host phone could not provide a cited answer. Try finding quotes on this page.";
                    }
                } catch {
                    if (request.signal.aborted) {
                        status.textContent = timedOut ? "The host phone took too long to answer." : "Stopped waiting for the answer.";
                    } else {
                        status.textContent = "Could not reach the host phone. Check your local network connection.";
                    }
                } finally {
                    clearTimeout(deadline);
                    pending = null;
                    field.readOnly = false;
                    submit.disabled = false;
                    stop.hidden = true;
                }
            });
            panel.hidden = false;
        }
        """#
}
