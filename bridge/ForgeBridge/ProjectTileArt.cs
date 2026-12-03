using System;
using System.Collections.Generic;
using System.IO;
using UnityEngine;
using UnityEngine.UI;

namespace ForgeBridge
{
    /// <summary>Original project artwork from the local profile or package.</summary>
    public static class ProjectTileArt
    {
        const string Prefix = "forge-project-art/";
        const string Discord = Prefix + "forge-discord.png";
        const string StarTrek = Prefix + "draft-star-trek.png";
        const string VintageCube = Prefix + "draft-vintage-cube.png";
        const string Featured = Prefix + "featured-event.png";
        const string Recent = Prefix + "recent-home-mode.png";
        const int MaxBytes = 1024 * 1024;

        static readonly Dictionary<string, Sprite> sprites = new Dictionary<string, Sprite>(StringComparer.Ordinal);
        static Sprite transparentFrame;

        internal static bool Owns(string path) =>
            path != null && sprites.TryGetValue(path, out var sprite) && sprite != null;

        internal static Sprite Acquire(string path) => Owns(path) ? sprites[path] : null;

        internal static string LoadEvent(string eventName)
        {
            var path = eventName switch
            {
                "PremierDraft_TRK" => StarTrek,
                "PremierDraft_VCUBE" => VintageCube,
                "Archenemy_Sparky" => Featured,
                _ => null
            };
            return path != null && Load(path) != null ? path : null;
        }

        internal static string LoadRecent() => Load(Recent) != null ? Recent : null;

        public static bool ApplyCarousel(string assetKey, string titleKey, GameObject images, Transform prefabAnchor,
            Image main, Image frame, Image frameBackground)
        {
            if (assetKey != "SocialMedia_Discord" || titleKey != "Forge/Carousel/ForgeDiscord_Title" ||
                images == null || prefabAnchor == null || main == null)
                return false;
            var sprite = Load(Discord);
            if (sprite == null) return false;

            // A null sprite can draw a solid quad. The next native slide replaces these sprites.
            if (!PrepareTransparentFrame()) return false;
            main.sprite = sprite;
            if (frame != null) frame.sprite = transparentFrame;
            if (frameBackground != null) frameBackground.sprite = transparentFrame;
            prefabAnchor.gameObject.SetActive(false);
            images.SetActive(true);
            return true;
        }

        // Decode once on the UI path before advertising ownership of a synthetic asset path.
        static Sprite Load(string path)
        {
            if (sprites.TryGetValue(path, out var sprite)) return sprite;
            var filename = path.Substring(Prefix.Length);
            var data = Environment.GetEnvironmentVariable("FORGEBRIDGE_DATA");
            var package = Environment.GetEnvironmentVariable("MTGAFORGE_PACKAGED_HOME_ART");
            if (!string.IsNullOrEmpty(data))
                sprite = Decode(Path.Combine(data, "art", filename));
            if (sprite == null && !string.IsNullOrEmpty(package))
                sprite = Decode(Path.Combine(package, filename));
            if (sprite == null && (path == Featured || path == Recent))
                sprite = Decode(Environment.GetEnvironmentVariable("MTGAFORGE_PACKAGED_TILE_ART"));
            sprites[path] = sprite;
            return sprite;
        }

        static byte[] ReadPng(string path)
        {
            if (string.IsNullOrEmpty(path)) return null;
            try
            {
                using (var input = File.OpenRead(path))
                {
                    if (input.Length < 33 || input.Length > MaxBytes) return null;
                    var bytes = new byte[(int)input.Length];
                    int offset = 0;
                    while (offset < bytes.Length)
                    {
                        int count = input.Read(bytes, offset, bytes.Length - offset);
                        if (count == 0) return null;
                        offset += count;
                    }
                    return LooksLikePng(bytes) ? bytes : null;
                }
            }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            catch (ArgumentException) { return null; }
        }

        internal static bool LooksLikePng(byte[] b)
        {
            if (b == null || b.Length < 33 || b[0] != 137 || b[1] != 80 || b[2] != 78 || b[3] != 71 ||
                b[4] != 13 || b[5] != 10 || b[6] != 26 || b[7] != 10 ||
                b[8] != 0 || b[9] != 0 || b[10] != 0 || b[11] != 13 ||
                b[12] != 73 || b[13] != 72 || b[14] != 68 || b[15] != 82) return false;
            return Dimension(b, 16) && Dimension(b, 20);
        }

        static bool Dimension(byte[] b, int at)
        {
            var n = ((uint)b[at] << 24) | ((uint)b[at + 1] << 16) | ((uint)b[at + 2] << 8) | b[at + 3];
            return n > 0 && n <= 2048;
        }

        static bool PrepareTransparentFrame()
        {
            if (transparentFrame != null) return true;
            Texture2D texture = null;
            try
            {
                texture = new Texture2D(1, 1, TextureFormat.RGBA32, false);
                texture.SetPixel(0, 0, Color.clear);
                texture.Apply(false, false);
                transparentFrame = MakeSprite(texture);
                return transparentFrame != null;
            }
            catch (UnityException) { return false; }
            finally
            {
                if (transparentFrame == null && texture != null) UnityEngine.Object.Destroy(texture);
            }
        }

        static Sprite MakeSprite(Texture2D texture)
        {
            var sprite = Sprite.Create(texture, new Rect(0, 0, texture.width, texture.height), new Vector2(0.5f, 0.5f), 100f);
            if (sprite == null) return null;
            texture.hideFlags = HideFlags.DontUnloadUnusedAsset;
            sprite.hideFlags = HideFlags.DontUnloadUnusedAsset;
            return sprite;
        }

        static Sprite Decode(string path)
        {
            var pixels = ReadPng(path);
            if (pixels == null) return null;
            Texture2D texture = null;
            Sprite sprite = null;
            try
            {
                texture = new Texture2D(2, 2, TextureFormat.RGBA32, false);
                if (!ImageConversion.LoadImage(texture, pixels)) return null;
                sprite = MakeSprite(texture);
                return sprite;
            }
            catch (UnityException) { return null; }
            catch (ArgumentException) { return null; }
            finally
            {
                if (sprite == null && texture != null) UnityEngine.Object.Destroy(texture);
            }
        }
    }
}
