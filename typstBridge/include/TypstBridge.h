#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// An in-memory typst world for one project root; not thread safe, use from one thread at a time.
typedef struct TWWorld TWWorld;

typedef enum : uint8_t {
    TWFormatPDF = 0,
    /// For the preview: large images become `twimage:` URLs, see `tw_preview_image`.
    TWFormatHTML = 1,
    /// Pages as SVG documents separated by NUL bytes.
    TWFormatSVG = 2,
    /// Lays out without output, for solveng's report.
    TWFormatCheck = 3,
    /// Caches PDF pages; empty output uses tw_world_preview_page, otherwise output is a complete PDF.
    TWFormatPDFPages = 4,
} TWFormat;

typedef struct {
    const uint8_t *_Nullable data;
    size_t len;
    uint64_t hash_high;
    uint64_t hash_low;
} TWPreviewPage;

size_t tw_world_preview_page_count(const TWWorld *_Nonnull world);
/// Borrowed bytes, valid until the next PDF-pages compile or world destruction; NULL for an invalid index.
TWPreviewPage tw_world_preview_page(const TWWorld *_Nonnull world, size_t index);

typedef struct {
    /// Exported document, NULL if compilation failed.
    uint8_t *_Nullable data;
    size_t len;
    /// JSON array of `{path, line, column, severity, message}`; detached diagnostics have an empty path.
    char *_Nonnull diagnostics;
} TWResult;

/// Typst version linked into the app.
const char *_Nonnull tw_version(void);

/// Scans fonts and builds the standard library ahead of the first compile.
void tw_warm_up(void);

/// Empties typst's memoization cache to free its memory, unless a compile runs; returns whether it did.
bool tw_trim(void);

TWWorld *_Nonnull tw_world_new(const char *_Nonnull root);
void tw_world_free(TWWorld *_Nonnull world);

/// Rescans the folders searched for fonts before the system's; returns whether the world's fonts changed.
bool tw_world_set_font_paths(TWWorld *_Nonnull world, const char *_Nonnull const *_Nullable paths, size_t count);

/// Sets the main file, relative to the root.
void tw_world_set_main(TWWorld *_Nonnull world, const char *_Nonnull path);

/// Serves `text` for the file at `path` (relative to the root) instead of its disk contents.
void tw_world_set_overlay(TWWorld *_Nonnull world, const char *_Nonnull path, const uint8_t *_Nonnull text, size_t len);
void tw_world_remove_overlay(TWWorld *_Nonnull world, const char *_Nonnull path);

/// Forgets cached disk contents so the next compile picks up external changes.
void tw_world_reset(TWWorld *_Nonnull world);

TWResult tw_world_compile(TWWorld *_Nonnull world, TWFormat format);
void tw_result_free(TWResult result);

/// solveng's `<solveng>` metadata from the last compile that produced a document, as JSON
/// `{blocks, elements: [{path, start, end, text, kind, active, integration}], defined, units}`; free with `tw_string_free`.
char *_Nonnull tw_world_solveng(TWWorld *_Nonnull world);

/// solveng's editor support: `op` (`mathTokens`, `documentTokens`, `conceals`, `complete`, `hover`, `fixes`,
/// `diagnostics`, `definition`, `usages`, `references`, `version`) on `document` with its context JSON `{files: [{path, text}], report, path, main}`, at a UTF-16
/// `offset`; answers JSON. Free with `tw_string_free`.
char *_Nonnull tw_solveng(const char *_Nonnull op, const uint8_t *_Nullable document, size_t document_len,
                          const uint8_t *_Nullable context, size_t context_len, uint32_t offset);

/// Syntax highlighting runs for `text` (markup, or code if `code`): `count` values, three per run of
/// UTF-16 start, UTF-16 length and tag (low byte) with style flags (bold 1, italic 2, math 4) from bit 8.
uint32_t *_Nonnull tw_highlight(const uint8_t *_Nullable text, size_t len, bool code, size_t *_Nonnull count);
void tw_highlight_free(uint32_t *_Nonnull runs, size_t count);

/// Math the editor shows as rendered while the caret is elsewhere: `count` values, five per entry of UTF-16 start,
/// UTF-16 length, replacement character (0 hides the range), and the UTF-16 start and end of its equation.
/// Free with `tw_highlight_free`.
uint32_t *_Nonnull tw_conceal(const uint8_t *_Nullable text, size_t len, size_t *_Nonnull count);

/// Downloads a package like `@preview/cetz:0.3.1` (or the newest `@preview/cetz`) into typst's package cache.
/// Returns "ok:<spec>" or "error:<message>"; free with `tw_string_free`. Blocks on the network.
char *_Nonnull tw_package_download(const char *_Nonnull spec);
void tw_string_free(char *_Nonnull string);

/// Refactors typst markup. The request is JSON `{op, text, start, length, all}` with UTF-16 offsets; `op` is
/// "candidates" (expressions to extract at the caret or selection), "extract" (into a variable; `all` replaces
/// every occurrence) or "inline" (the variable at `start`). The response is JSON `{error?, candidates, edits,
/// names, count}`, edits as `{start, length, text}` in the old text, names as `[start, length]` in the new one.
/// Free with `tw_string_free`.
char *_Nonnull tw_refactor(const char *_Nonnull request);
/// `formatted` (a formatter's output for `original`) with lists `original` wrote in rows of several items, like
/// table cells, in those rows again; free with `tw_string_free`.
char *_Nonnull tw_keep_line_breaks(const uint8_t *_Nullable original, size_t original_len,
                                   const uint8_t *_Nullable formatted, size_t formatted_len);

/// The large images of one HTML preview's recent outputs, for HTML from an external compiler; thread safe.
typedef struct TWPreviewImages TWPreviewImages;
TWPreviewImages *_Nonnull tw_preview_images_new(void);
void tw_preview_images_free(TWPreviewImages *_Nonnull images);
/// Swaps large `data:` images in `html` for `twimage:///<mime>/<id>` URLs; free with `tw_bytes_free`.
uint8_t *_Nonnull tw_preview_images_rewrite(TWPreviewImages *_Nonnull images, const uint8_t *_Nullable html, size_t len,
                                            size_t *_Nonnull out_len);
/// The bytes behind a `twimage:` id, NULL once no recent output uses it; free with `tw_bytes_free`.
uint8_t *_Nullable tw_preview_image(uint64_t id, size_t *_Nonnull out_len);
void tw_bytes_free(uint8_t *_Nonnull data, size_t len);

/// GitHub flavored Markdown as HTML, math as MathML and code with syntect classes; free with `tw_string_free`.
char *_Nonnull tw_markdown_html(const uint8_t *_Nullable text, size_t len);
/// The Markdown editor's blocks as JSON; free with `tw_string_free`.
char *_Nonnull tw_markdown_blocks(const uint8_t *_Nullable text, size_t len);
/// One block of Markdown rendered for the editor; free with `tw_string_free`.
char *_Nonnull tw_markdown_block_html(const uint8_t *_Nullable text, size_t len);
/// A typst document calculating solveng cells (JSON array of strings) a page each, importing `package` (empty for
/// `@preview/solveng`); free with `tw_string_free`.
char *_Nonnull tw_markdown_notebook(const uint8_t *_Nullable cells, size_t len, const char *_Nonnull package);
/// CSS for the code classes in `tw_markdown_html`, light and dark; free with `tw_string_free`.
char *_Nonnull tw_markdown_code_css(void);
