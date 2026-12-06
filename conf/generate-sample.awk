# 固定样本。期望：100000 请求，500 个 IP，5000 次 500，10000 次 404，85000 次 200。
BEGIN {
    count = 100000
    if (rows > 0) count = rows
    for (i = 0; i < count; i++) {
        ip = sprintf("10.20.%d.%d", int((i % 500) / 250), i % 250 + 1)
        code = i % 20 == 0 ? 500 : (i % 20 == 1 || i % 20 == 2 ? 404 : 200)
        printf "%s - - [01/Nov/2026:%02d:%02d:00 +0800] \"GET /page/%02d HTTP/1.1\" %d 123 \"-\" \"logops-sample\"\n", ip, int(i / 100) % 24, i % 60, int(i / 10) % 20, code
    }
}
