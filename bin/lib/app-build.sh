app_build_number() {
    git rev-list --count HEAD 2>/dev/null || echo 0
}
