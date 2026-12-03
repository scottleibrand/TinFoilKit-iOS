const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const source = fs.readFileSync(
    path.resolve(__dirname, "../../Sources/TinfoilKit/HouseholdModelAnswerMarkup.swift"),
    "utf8"
);
const script = source.match(/static let script = #"""([\s\S]*?)"""#/)?.[1];
assert.ok(script, "The Swift source contains the host answer browser script");

function element(tag) {
    return {
        tag, listeners: {}, children: [], textContent: "",
        addEventListener(name, handler) { this.listeners[name] = handler; },
        append(...children) { this.children.push(...children); },
        replaceChildren(...children) { this.children = children; },
        setAttribute(name, value) { this[name] = value; }
    };
}

async function verify() {
    const form = element("form");
    const field = element("input");
    const submit = element("button");
    const stop = element("button");
    const status = element("p");
    const results = element("div");
    const panel = element("div");
    const window = element();
    const passageID = "reference-weather-guide-2";
    const privateID = "reference-private-note-1";
    const bookPath = "radio-wa-53033.html";
    const longestBookPath = "a".repeat(91) + ".html";
    let bookShared = false;
    const elements = {
        form, "#host-answer-question": field, "#host-answer-stop": stop,
        "#host-answer-status": status, "#host-answer-results": results
    };
    form.querySelector = selector => selector === 'button[type="submit"]' ? submit : null;
    panel.querySelector = selector => elements[selector] ?? null;
    const document = {
        querySelector(selector) {
            if (selector === "#household-model-answer") return panel;
            if (bookShared && ['a[data-household-book="weather"]', 'a[data-household-book="offline-starter"]'].includes(selector)) {
                return element("a");
            }
            return null;
        },
        getElementById: id => ({
            [passageID]: { id: passageID, hasAttribute: name => name === "data-reference-passage" },
            [privateID]: { id: privateID, hasAttribute: () => false }
        })[id],
        createElement: element,
        createTextNode: text => ({ text })
    };

    const requests = [];
    let waitForCancellation = false;
    vm.runInNewContext(script, {
        document, window, location: { pathname: "/household" }, AbortController, setTimeout, clearTimeout,
        async fetch(target, options) {
            requests.push({ target, options });
            if (waitForCancellation) {
                return new Promise((_, reject) => {
                    options.signal.addEventListener("abort", () => reject(new Error("cancelled")), { once: true });
                });
            }
            return {
                ok: true,
                async json() {
                    return {
                        answer: "<img src=x onerror=alert(1)> Near the coast [1]. Radio coverage [4] [5]. [2] [3] [6] [7] [8] [9] [10] [11] [12] [13] [14] [15]",
                        citations: [
                            { number: 1, title: "Tsunami guide", anchor: passageID },
                            { number: 2, title: "External", anchor: "https://example.invalid" },
                            { number: 3, title: "Private note", anchor: privateID },
                            { number: 4, title: "King County radio record", bookPath, bookID: "weather" },
                            { number: 5, title: "Maximum length", bookPath: longestBookPath, bookID: "weather" },
                            { number: 6, title: "Ambiguous", anchor: passageID, bookPath, bookID: "weather" },
                            { number: 7, title: "Too long", bookPath: "a" + longestBookPath, bookID: "weather" },
                            { number: 8, title: "External book", bookPath: "https://example.invalid/index.html", bookID: "weather" },
                            { number: 9, title: "Path separator", bookPath: "../index.html", bookID: "weather" },
                            { number: 10, title: "Encoded path", bookPath: "%2e%2e%2findex.html", bookID: "weather" },
                            { number: 11, title: "Query", bookPath: "index.html?private=1", bookID: "weather" },
                            { number: 12, title: "Uppercase", bookPath: "Index.html", bookID: "weather" },
                            { number: 13, title: "Trailing newline", bookPath: "index.html\n", bookID: "weather" },
                            { number: 14, title: "Starter guide", bookPath: "earthquake-safety.html", bookID: "offline-starter" },
                            { number: 15, title: "Unknown book", bookPath: "earthquake-safety.html", bookID: "missing" }
                        ]
                    };
                }
            };
        }
    });
    assert.equal(panel.hidden, false);
    assert.equal(requests.length, 0);
    const submitForm = () => {
        const event = { preventDefault() { this.prevented = true; } };
        const submitted = form.listeners.submit(event);
        assert.equal(event.prevented, true);
        return submitted;
    };
    field.value = "unusual ocean roar";
    field.listeners.input();
    assert.equal(requests.length, 0);
    await submitForm();

    assert.equal(requests.length, 1);
    const { target, options } = requests[0];
    assert.equal(target, "/household");
    assert.equal(options.method, "POST");
    assert.equal(options.mode, "same-origin");
    assert.equal(options.credentials, "same-origin");
    assert.equal(options.redirect, "error");
    assert.equal(options.headers["Content-Type"], "application/json");
    assert.equal(options.headers["X-Tinfoil-Host-Answer"], "1");
    assert.deepEqual(JSON.parse(options.body), { question: field.value });
    const paragraph = results.children[0];
    assert.equal(paragraph.tag, "p");
    assert.match(paragraph.children[0].text, /<img src=x/);
    const links = paragraph.children.filter(child => child.tag === "a");
    assert.deepEqual(links.map(link => link.href), ["#" + passageID]);
    assert.match(links[0]["aria-label"], /Tsunami guide/);

    bookShared = true;
    await submitForm();
    const bookLinks = results.children[0].children.filter(child => child.tag === "a");
    assert.deepEqual(bookLinks.map(link => link.href), [
        "#" + passageID, "/household?book=" + bookPath, "/household?book=" + longestBookPath,
        "/household?book-id=offline-starter&book=earthquake-safety.html"
    ]);
    assert.match(bookLinks[1]["aria-label"], /King County radio record/);

    waitForCancellation = true;
    const pending = submitForm();
    assert.equal(submit.disabled, true);
    assert.equal(field.readOnly, true);
    assert.equal(stop.hidden, false);
    await submitForm();
    assert.equal(requests.length, 3, "The form sends a single request at a time");
    stop.listeners.click();
    await pending;
    assert.equal(requests[2].options.signal.aborted, true);
    assert.equal(submit.disabled, false);
    assert.equal(field.readOnly, false);
    assert.equal(stop.hidden, true);
    assert.match(status.textContent, /Stopped waiting/);
    window.listeners.pagehide();
    assert.equal(field.value, "");
    assert.deepEqual(results.children, []);
    console.log("Verified guest opt-in, same-origin request, local citations, and cancellation.");
}

verify().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
