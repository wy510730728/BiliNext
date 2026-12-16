import Foundation
import Testing

@testable import BiliNextCore

@Test func emotePanelKeepsUsablePackagesInOrderWithTheirKinds() {
    let packages = EmoteParser.panel([
        "packages": [
            [
                "id": 1, "text": "小黄脸", "url": "http://i0.hdslb.com/icon.png", "type": 1,
                "meta": ["size": 1],
                "emote": [
                    ["id": 11, "text": "[doge]", "url": "http://i0.hdslb.com/doge.png"],
                    [
                        "id": 12, "text": "[大会员]", "url": "https://i0.hdslb.com/vip.png",
                        "flags": ["unlocked": false],
                    ],
                    ["id": 13, "text": "", "url": "https://i0.hdslb.com/empty.png"],
                    ["id": 14, "text": "[无图]", "url": ""],
                ],
            ],
            [
                "id": "2", "text": "颜文字", "type": 4,
                // Kaomoji repeat their text in `url`; it is not a picture.
                "emote": [
                    ["id": 21, "text": "(⌒▽⌒)", "url": "(⌒▽⌒)", "flags": ["unlocked": false]]
                ],
            ],
            [
                "id": 3, "text": "大表情", "type": 3, "meta": ["size": 2],
                "emote": [["id": 31, "text": "[大]", "url": "https://i0.hdslb.com/big.png"]],
            ],
            ["id": 4, "text": "空包", "emote": []],

            ["text": "无编号", "emote": [["id": 41, "text": "[x]", "url": "https://a/x.png"]]],
        ]
    ])
    #expect(packages.map(\.id) == [1, 2, 3])
    // The live panel marks every emote, free ones included, as not unlocked.
    let faces = packages[0]
    #expect(faces.name == "小黄脸" && !faces.isText)
    #expect(faces.icon?.scheme == "https")
    #expect(faces.emotes.map(\.text) == ["[doge]", "[大会员]"])
    #expect(faces.emotes[0].url?.absoluteString == "https://i0.hdslb.com/doge.png")
    #expect(packages[1].isText && packages[1].emotes.map(\.text) == ["(⌒▽⌒)"])
    #expect(packages[1].emotes[0].url == nil)
    #expect(packages[2].emotes[0].size == 2 && faces.emotes[0].size == 1)
    #expect(EmoteParser.panel([:]).isEmpty)
}
