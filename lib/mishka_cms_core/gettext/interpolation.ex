# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Gettext.Interpolation do
  @moduledoc """
  The interpolation of `MishkaCmsCore.Gettext`: its messages are MessageFormat 2 (MF2), formatted
  in the process's Localize locale by `Localize.Gettext.Interpolation`.

  A message is plain text, `{$name}` for a binding, or one `.match` message for words with plural
  forms, which picks the form the reader's language needs for the count and writes the count in
  that language's digits:

      gettext(".input {$count :number}\\n.match $count\\none {{One comment}}\\n* {{{$count} comments}}",
        count: n
      )

  A message Ecto, Ash or Phoenix wrote in Gettext's own `%{name}` reads as `{$name}`, so the
  `errors` domain keeps its words as they are. A literal brace is written `\\{` and `\\}`.

  A placeholder is wrapped in bidi isolates (U+2066 to U+2069) where its value may not run in the
  message's direction, TR35's Default Bidi Strategy: right for a page. Text that is not shown in a
  page (a mail subject, a plain-text mail, an API error message) is written with
  `MishkaCmsCore.Localized.plain/3`, which formats the same message without them.

  The site's backend names this module too, so a word `MishkaCmsCore.Gettext` forwards to it is
  read the same way.
  """
  use Localize.Gettext.Interpolation
end
