# CircuiteFoundation acceptance

## Local artifact open failures

The [host FileSystem](Sources/CircuiteFoundationFileSystem/DESIGN.md)
classifies a failed relative descriptor lookup after successful cleanup.
The actor, admission budget and descriptor lifetime remain unchanged.

| Observation | Exact read | Source discovery |
|---|---|---|
| A component is absent (ENOENT) | resourceUnavailable | access(resourceUnavailable) |
| Symlink rejection, invalid parent, access denied or other errors | Preserve the original failure category | Preserve the wrapped failure |
| Lookup and cleanup both fail | Preserve both errors | Preserve both errors |

Use the failing lookup's captured error. Do not infer absence from message
text or a separate path probe. Exercise missing leaves and ancestors, invalid
parents, symlink rejection and root reuse after a failed open. No portable
target or public enum changes are required.
