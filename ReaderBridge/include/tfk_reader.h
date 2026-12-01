#pragma once

#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct TFKArchive TFKArchive;
typedef struct TFKResource TFKResource;
typedef struct TFKDirectResource TFKDirectResource;
typedef struct TFKEntryMetadata TFKEntryMetadata;
typedef struct TFKTitleMatches TFKTitleMatches;

/* Callers supply valid file and path strings and release owned handles. An
 * error output, if provided, must point to an empty slot. Read operations
 * may run simultaneously while the archive remains open. */
TFKArchive *tfk_archive_open(const char *file, char **error);
void tfk_archive_close(TFKArchive *archive);
uint32_t tfk_archive_entry_count(const TFKArchive *archive);
/* Returns null on success or an owned error string. */
char *tfk_archive_verify_checksum(const TFKArchive *archive);
char *tfk_archive_title(const TFKArchive *archive);
TFKResource *tfk_archive_main(const TFKArchive *archive, char **error);
TFKResource *tfk_archive_resource(const TFKArchive *archive, const char *path, char **error);
/* Resolves redirects and opens an uncompressed item without reading its bytes.
 * A null result with no error means the item needs the ordinary compressed reader.
 * The handle retains the open archive, and its MIME string is borrowed. */
TFKDirectResource *tfk_archive_direct_resource(const TFKArchive *archive, const char *path, char **error);
const char *tfk_direct_resource_mime(const TFKDirectResource *resource);
uint64_t tfk_direct_resource_size(const TFKDirectResource *resource);
/* Reads exactly count bytes into caller-owned storage. Each read is limited to 1 MiB.
 * On failure the buffer may contain a partial read. */
bool tfk_direct_resource_read(const TFKDirectResource *resource, uint64_t offset, uint8_t *buffer, size_t count, char **error);
void tfk_direct_resource_close(TFKDirectResource *resource);
/* Stage a large XZ- or Zstandard-compressed PDF into a caller-owned empty file.
 * The file descriptor is borrowed and is not closed. Returns 1 on success,
 * 0 when the caller should use the ordinary reader, or -1 on error. The
 * caller removes partial output. A supplied cancellation callback is called
 * synchronously and may be null. */
int32_t tfk_archive_extract_compressed_pdf(const TFKArchive *archive, const char *path,
    int output_fd, bool (*should_cancel)(void *), void *context, char **error);
/* Stage a nonempty XZ- or Zstandard-compressed audio/video resource. The same
 * extraction and descriptor rules as for PDF apply. Exceeding maximum_bytes
 * returns an error before any output is written. */
int32_t tfk_archive_extract_compressed_media(const TFKArchive *archive, const char *path,
    int output_fd, uint64_t maximum_bytes, bool (*should_cancel)(void *), void *context, char **error);

/* Resolve redirects and read a resource MIME type without decoding its blob.
 * The caller frees the MIME type with tfk_string_free. */
char *tfk_archive_resource_mime(const TFKArchive *archive, const char *path, char **error);

/* Follows redirects using directory entries only. Free the returned path
 * with tfk_string_free. A null result with no error means the path is absent. */
char *tfk_archive_resolved_path(const TFKArchive *archive, const char *path, char **error);

/* Returns a non-redirect HTML article at a URL-table index. A null result
 * with no error means the entry is outside the searchable article set. */
TFKResource *tfk_archive_article(const TFKArchive *archive, uint32_t index, char **error);
/* Returns at most maximum_bytes of an HTML article for indexing. An unreadable
 * compressed cluster can be skipped with a null result and no error. */
TFKResource *tfk_archive_article_prefix(const TFKArchive *archive, uint32_t index, size_t maximum_bytes, char **error);

/* The result owns up to 30 title matches. Entry metadata is borrowed until
 * the result is closed. Entry lookup returns null after the final match. */
TFKTitleMatches *tfk_archive_title_prefix(const TFKArchive *archive, const char *prefix, char **error);
const TFKEntryMetadata *tfk_title_matches_entry(const TFKTitleMatches *matches, size_t index);
void tfk_title_matches_close(TFKTitleMatches *matches);

/* Returns a non-redirect PDF entry without reading the PDF bytes. A null
 * result with no error means the entry is not a PDF. */
TFKEntryMetadata *tfk_archive_pdf_entry(const TFKArchive *archive, uint32_t index, char **error);
const char *tfk_entry_metadata_path(const TFKEntryMetadata *entry);
const char *tfk_entry_metadata_title(const TFKEntryMetadata *entry);
void tfk_entry_metadata_close(TFKEntryMetadata *entry);

/* Resource strings and bytes are borrowed until the resource is closed. */
const char *tfk_resource_path(const TFKResource *resource);
const char *tfk_resource_title(const TFKResource *resource);
const char *tfk_resource_mime(const TFKResource *resource);
const uint8_t *tfk_resource_bytes(const TFKResource *resource, size_t *length);
void tfk_resource_close(TFKResource *resource);
void tfk_string_free(char *value);
