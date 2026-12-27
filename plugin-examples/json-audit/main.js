ObjC.import('Foundation');

function readStandardInput() {
    var data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
    var text = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
    return ObjC.unwrap(text);
}

function writeStandardOutput(text) {
    var data = $(text).dataUsingEncoding($.NSUTF8StringEncoding);
    $.NSFileHandle.fileHandleWithStandardOutput.writeData(data);
}

function getHeader(headers, name) {
    if (!headers) return '';
    var target = name.toLowerCase();
    var keys = Object.keys(headers);
    for (var i = 0; i < keys.length; i += 1) {
        if (keys[i].toLowerCase() === target) {
            return String(headers[keys[i]]);
        }
    }
    return '';
}

function analyze() {
    var annotations = [];
    try {
        var event = JSON.parse(readStandardInput());
        var flow = event.flow || {};
        var contentType = getHeader(flow.responseHeaders, 'Content-Type');
        var body = flow.responseBodyText || '';
        var trimmed = body.trim();
        var looksLikeJSON = contentType.toLowerCase().indexOf('json') >= 0 ||
            trimmed.charAt(0) === '{' || trimmed.charAt(0) === '[';

        if (looksLikeJSON) {
            if (!trimmed) {
                annotations.push({
                    title: 'JSON 响应为空',
                    detail: 'Content-Type 指向 JSON，但响应正文为空。',
                    severity: 'warning',
                    category: 'json'
                });
            } else {
                try {
                    var parsed = JSON.parse(trimmed);
                    var summary = Array.isArray(parsed)
                        ? '数组，共 ' + parsed.length + ' 项'
                        : '对象，共 ' + Object.keys(parsed).length + ' 个顶层字段';
                    annotations.push({
                        title: 'JSON 结构有效',
                        detail: '解析成功：' + summary + '。',
                        severity: 'success',
                        category: 'json'
                    });
                } catch (parseError) {
                    annotations.push({
                        title: 'JSON 解析失败',
                        detail: String(parseError),
                        severity: 'error',
                        category: 'json'
                    });
                }
            }
        }
    } catch (error) {
        annotations.push({
            title: '插件输入解析失败',
            detail: String(error),
            severity: 'error',
            category: 'plugin'
        });
    }

    writeStandardOutput(JSON.stringify({ annotations: annotations }));
}

analyze();
