using UnityEditor;
using UnityEngine;
using UnityEngine.UI;
using System.IO;

public static class BuildUiBundle
{
    public static void BuildBatch() { Build(); }

    [MenuItem("轻舟/构建 QZ 悬浮菜单 PrefabBundle")]
    public static void Build()
    {
        var root = new GameObject("SocialFold");
        var canvas = root.AddComponent<Canvas>();
        canvas.renderMode = RenderMode.ScreenSpaceOverlay;
        canvas.sortingOrder = 30000;
        var scaler = root.AddComponent<CanvasScaler>();
        scaler.uiScaleMode = CanvasScaler.ScaleMode.ScaleWithScreenSize;
        scaler.referenceResolution = new Vector2(1080, 1920);
        root.AddComponent<GraphicRaycaster>();

        var bg = new GameObject("Background");
        bg.transform.SetParent(root.transform, false);
        var img = bg.AddComponent<Image>();
        img.color = new Color(0f, 0f, 0f, 0.72f);
        var rt = bg.GetComponent<RectTransform>();
        rt.sizeDelta = new Vector2(520, 760);
        rt.anchoredPosition = Vector2.zero;

        AddText(bg.transform, "轻舟 QZ 菜单", 44, new Vector2(0, 320), new Vector2(500, 70));
        AddButton(bg.transform, "无敌", 220);
        AddButton(bg.transform, "自瞄", 130);
        AddButton(bg.transform, "绘制", 40);
        AddButton(bg.transform, "关闭", -50);
        AddText(bg.transform, "QZ 文件替换测试版", 22, new Vector2(0, -320), new Vector2(500, 40));

        PrefabUtility.SaveAsPrefabAsset(root, "Assets/QZSocialFold.prefab");
        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();

        var dir = "UiBuild";
        Directory.CreateDirectory(dir);
        var manifest = BuildPipeline.BuildAssetBundles(dir,
            new[] { new AssetBundleBuild {
                assetBundleName = "qz_menu.unity3d",
                assetNames = new[] { "Assets/QZSocialFold.prefab" } } },
            BuildAssetBundleOptions.ForceRebuildAssetBundle, BuildTarget.iOS);
        Debug.Log("QZ UI bundle built: " + (manifest != null));
    }

    static void AddText(Transform parent, string s, int size, Vector2 pos, Vector2 sz)
    {
        var go = new GameObject("Label");
        go.transform.SetParent(parent, false);
        var t = go.AddComponent<Text>();
        t.text = s; t.fontSize = size; t.alignment = TextAnchor.MiddleCenter;
        t.color = Color.white; t.font = Resources.GetBuiltinResource<Font>("LegacyRuntime.ttf");
        var rt = go.GetComponent<RectTransform>();
        rt.sizeDelta = sz; rt.anchoredPosition = pos;
    }

    static void AddButton(Transform parent, string label, float y)
    {
        var go = new GameObject("Btn_" + label);
        go.transform.SetParent(parent, false);
        var img = go.AddComponent<Image>();
        img.color = new Color(0.1f, 0.35f, 0.85f, 0.95f);
        var rt = go.GetComponent<RectTransform>();
        rt.sizeDelta = new Vector2(380, 70);
        rt.anchoredPosition = new Vector2(0, y);
        var b = go.AddComponent<Button>();
        AddText(go.transform, label, 30, Vector2.zero, new Vector2(380, 70));
    }
}
