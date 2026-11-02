import io

p = r"D:\vibe_coding\my_web\app_flutter\lib\data\task_store.dart"
s = io.open(p, encoding="utf-8").read()

start = s.index("        await db.execute(_createAppMetaSql);\n        await _seedLists(db);")
end = s.index(");", s.index("await _insertAll(", start)) + 3
old = s[start:end]

new = """        await db.execute(_createAppMetaSql);
        // 交付版本不预置任何东西：没有示例任务，也没有默认清单。
        // 用户第一次打开就是一张白纸，不会被别人的「收件箱 / 工作 / 个人 / 订阅」占位。"""

s = s[:start] + new + s[end:]
io.open(p, "w", encoding="utf-8", newline="\n").write(s)
print("phone seeding removed")
