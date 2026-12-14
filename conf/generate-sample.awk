# 固定样本。默认 100000 请求，500 个 IP，5000 次 500，10000 次 404。
BEGIN {
    count = rows > 0 ? rows : 100000
    # 以千分比给 20 个路径分配流量。每 1000 次按固定步长遍历所有桶。
    split("180 135 110 90 75 65 55 45 40 35 30 27 24 21 18 15 12 10 8 5", weight, " ")
    for (j = 1; j <= 20; j++)
        for (k = 0; k < weight[j]; k++) path[bucket++] = j - 1
    if (bucket != 1000) exit 1

    # 按小时权重划分时间段，凌晨低谷、午间次峰、晚间高峰。
    split("20 13 9 6 5 8 15 28 45 56 61 65 72 58 49 47 50 54 63 78 92 84 59 33", traffic, " ")
    for (h = 1; h <= 24; h++) sum += traffic[h]
    i = 0
    for (h = 1; h <= 24; h++) {
        cumulative += traffic[h]
        start = i
        end = int(count * cumulative / sum)
        for (; i < end; i++) {
            sec = int(3600 * (i - start) / (end - start))
            ip = sprintf("10.20.%d.%d", int((i % 500) / 250), i % 250 + 1)
            code = i % 20 == 0 ? 500 : (i % 20 == 1 || i % 20 == 2 ? 404 : 200)
            url = path[(i * 137 + int(i / 1000)) % 1000]
            printf "%s - - [01/Nov/2026:%02d:%02d:%02d +0800] \"GET /page/%02d HTTP/1.1\" %d 123 \"-\" \"logops-sample\"\n", ip, h - 1, int(sec / 60), sec % 60, url, code
        }
    }
}
