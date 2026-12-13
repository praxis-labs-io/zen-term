#!/bin/bash
[ -n "$HC_TERMINAL_ID" ] || exit 0
command -v zen >/dev/null 2>&1 || exit 0
zen context --agent agy --hook-json 2>/dev/null || exit 0
