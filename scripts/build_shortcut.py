#!/usr/bin/env python3
"""Generate an unsigned Apple Shortcut (.shortcut) for EhSwift SideStore auto-refresh.

Sign the output on macOS so anyone on iOS can import it directly:
  shortcuts sign --mode anyone --input build/EhSwift-Auto-Refresh.unsigned.shortcut \
    --output shortcuts/EhSwift-Auto-Refresh.shortcut
"""

from __future__ import annotations

import argparse
import plistlib
import uuid
from pathlib import Path


def make_uuid() -> str:
    return str(uuid.uuid4()).upper()


def build_shortcut_plist() -> dict:
    wifi_uuid = make_uuid()
    cond_group_uuid = make_uuid()
    enable_vpn_uuid = make_uuid()
    refresh_uuid = make_uuid()
    disable_vpn_uuid = make_uuid()

    actions = [
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.comment",
            "WFWorkflowActionParameters": {
                "WFCommentActionText": (
                    "EhSwift 自动续签快捷指令（SideStore + LocalDevVPN）\n"
                    "仅在连接 Wi-Fi 时执行，自动开启 LocalDevVPN → 刷新 SideStore 全部应用 → 关闭 LocalDevVPN。\n"
                    "建议配合「快捷指令 → 自动化」（如充电或凌晨定时，关闭运行前询问）实现全自动续签。"
                )
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.getwifi",
            "WFWorkflowActionParameters": {
                "UUID": wifi_uuid,
                "WFNetworkDetailsNetwork": "Wi-Fi",
                "WFWiFiDetail": "Network Name",
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.conditional",
            "WFWorkflowActionParameters": {
                "GroupingIdentifier": cond_group_uuid,
                "WFCondition": 100,  # Has Any Value
                "WFControlFlowMode": 0,  # If
                "WFInput": {
                    "Type": "Variable",
                    "Variable": {
                        "Value": {
                            "OutputName": "Network Details",
                            "OutputUUID": wifi_uuid,
                            "Type": "ActionOutput",
                        },
                        "WFSerializationType": "WFTextTokenAttachment",
                    },
                },
            },
        },
        {
            "WFWorkflowActionIdentifier": "com.jkcoxson.LocalDevVPN.ControlLocalDevVPNIntent",
            "WFWorkflowActionParameters": {
                "UUID": enable_vpn_uuid,
                "ShowWhenRun": False,
                "operation": "enable",
                "intermediateAddressPolicy": "appSetting",
                "AppIntentDescriptor": {
                    "TeamIdentifier": "42Q7QX86GV",
                    "BundleIdentifier": "com.jkcoxson.LocalDevVPN",
                    "Name": "LocalDevVPN",
                    "AppIntentIdentifier": "ControlLocalDevVPNIntent",
                },
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.delay",
            "WFWorkflowActionParameters": {
                "WFDelayTime": 8.0,
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.comment",
            "WFWorkflowActionParameters": {
                "WFCommentActionText": (
                    "提示：因每位用户的 SideStore 使用自己的 Apple ID 签名，若下方显示「未知操作 / Unknown Action」，"
                    "删除该步骤并点击底部搜索添加「SideStore → Refresh All Apps（刷新所有应用）」即可。"
                )
            },
        },
        {
            "WFWorkflowActionIdentifier": "com.SideStore.SideStore.RefreshAllIntent",
            "WFWorkflowActionParameters": {
                "UUID": refresh_uuid,
                "ShowWhenRun": False,
                "AppIntentDescriptor": {
                    "BundleIdentifier": "com.SideStore.SideStore",
                    "Name": "SideStore",
                    "AppIntentIdentifier": "RefreshAllIntent",
                },
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.delay",
            "WFWorkflowActionParameters": {
                "WFDelayTime": 5.0,
            },
        },
        {
            "WFWorkflowActionIdentifier": "com.jkcoxson.LocalDevVPN.ControlLocalDevVPNIntent",
            "WFWorkflowActionParameters": {
                "UUID": disable_vpn_uuid,
                "ShowWhenRun": False,
                "operation": "disable",
                "intermediateAddressPolicy": "appSetting",
                "AppIntentDescriptor": {
                    "TeamIdentifier": "42Q7QX86GV",
                    "BundleIdentifier": "com.jkcoxson.LocalDevVPN",
                    "Name": "LocalDevVPN",
                    "AppIntentIdentifier": "ControlLocalDevVPNIntent",
                },
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.comment",
            "WFWorkflowActionParameters": {
                "WFCommentActionText": (
                    "【可选】如果你平时常驻 Shadowrocket（小火箭）等代理软件，"
                    "可在此下方添加一步「Shadowrocket → 打开连接」，续签结束后自动恢复代理。"
                )
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.conditional",
            "WFWorkflowActionParameters": {
                "GroupingIdentifier": cond_group_uuid,
                "WFControlFlowMode": 2,  # End If
            },
        },
    ]

    return {
        "WFWorkflowActions": actions,
        "WFWorkflowClientVersion": "2700.0.4",
        "WFWorkflowHasOutputFallback": False,
        "WFWorkflowHasShortcutInputVariables": False,
        "WFWorkflowIcon": {
            "WFWorkflowIconGlyphNumber": 59771,
            "WFWorkflowIconStartColor": 4271458815,  # Teal accent
        },
        "WFWorkflowImportQuestions": [],
        "WFWorkflowInputContentItemClasses": [
            "WFAppContentItem",
            "WFAppStoreAppContentItem",
            "WFArticleContentItem",
            "WFContactContentItem",
            "WFDateContentItem",
            "WFEmailAddressContentItem",
            "WFGenericFileContentItem",
            "WFImageContentItem",
            "WFiTunesProductContentItem",
            "WFLocationContentItem",
            "WFDCMapsLinkContentItem",
            "WFAVAssetContentItem",
            "WFPDFContentItem",
            "WFPhoneNumberContentItem",
            "WFRichTextContentItem",
            "WFSafariWebPageContentItem",
            "WFStringContentItem",
            "WFURLContentItem",
        ],
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowOutputContentItemClasses": [],
        "WFWorkflowTypes": [],
    }


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Build unsigned EhSwift auto-refresh Apple Shortcut file."
    )
    parser.add_argument(
        "--output",
        required=True,
        type=Path,
        help="Output path for the unsigned .shortcut file",
    )
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("wb") as fh:
        plistlib.dump(build_shortcut_plist(), fh, fmt=plistlib.FMT_BINARY)


if __name__ == "__main__":
    main()
