# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Noli Paolo
# 150:1:1 Versione dei programmi (bcdd e bcdd-editor): sorgente unica nel file `VERSION` alla radice di BcddTool,
# 150:1:2 incorporato in compilazione. Si cambia solo quel file.
import std/strutils

const BcddVersione* = staticRead("../VERSION").strip
