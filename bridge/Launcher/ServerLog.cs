using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace MtgaForgeLauncher
{
    /// <summary>Follows the Forge server's log file and turns its connection events into plain sentences.</summary>
    sealed class ServerLog
    {
        const int BytesPerPoll = 64 * 1024;
        const int MaxLineBytes = 64 * 1024;
        readonly string path;
        readonly byte[] readBuffer = new byte[BytesPerPoll];
        readonly byte[] lineBuffer = new byte[MaxLineBytes];
        long position;
        long lastLength;
        int lineLength;
        bool oversizedLine;

        public ServerLog(string path) { this.path = path; }

        /// <summary>Returns complete, nonempty UTF-8 lines. Later polls drain any unread backlog.</summary>
        public string[] ReadNew()
        {
            if (!File.Exists(path)) return Array.Empty<string>();
            try
            {
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                {
                    long length = fs.Length;
                    // An observed shrink starts a new log, even if a backlog kept position below its new length.
                    if (length < lastLength)
                    {
                        position = 0;
                        lineLength = 0;
                        oversizedLine = false;
                    }
                    lastLength = length;
                    if (length == position) return Array.Empty<string>();
                    fs.Position = position;
                    int count = fs.Read(readBuffer, 0, (int)Math.Min(readBuffer.Length, length - position));
                    position += count;

                    var lines = new List<string>();
                    for (int i = 0; i < count; i++)
                    {
                        byte value = readBuffer[i];
                        if (value == '\n')
                        {
                            if (lineLength > 0 && lineBuffer[lineLength - 1] == '\r') lineLength--;
                            if (!oversizedLine && lineLength > 0)
                                lines.Add(Encoding.UTF8.GetString(lineBuffer, 0, lineLength));
                            lineLength = 0;
                            oversizedLine = false;
                        }
                        else if (lineLength < MaxLineBytes) lineBuffer[lineLength++] = value;
                        else oversizedLine = true; // Drop the entire overlong record through its LF.
                    }
                    return lines.ToArray();
                }
            }
            catch (IOException) { return Array.Empty<string>(); }
            catch (UnauthorizedAccessException) { return Array.Empty<string>(); }
        }

        /// <summary>A player-facing sentence for a log line, or null when the line is not one of the events worth showing.</summary>
        public static string Translate(string raw)
        {
            string l = raw.Trim();
            Match m;
            if ((m = Regex.Match(l, @"FD online: '.*' queues in \S+ with friend code (\S+)")).Success) return "Waiting for your friend (code " + m.Groups[1].Value + ")...";
            if (Regex.IsMatch(l, @"FD online: '.*' queues in ")) return "In the queue. Waiting for an opponent...";
            if ((m = Regex.Match(l, @"FD online: paired with (.+) as (host|guest)")).Success) return "Matched with " + m.Groups[1].Value + ". The game is starting.";
            if ((m = Regex.Match(l, @"FD online: no match \((.+)\)")).Success) return "No match: " + m.Groups[1].Value;
            if ((m = Regex.Match(l, @"FD online: join failed: (.+)$")).Success) return "Could not join: " + m.Groups[1].Value;
            if (Regex.IsMatch(l, @"table queue: waiting in ")) return "Looking for a draft table...";
            if ((m = Regex.Match(l, @"FD premier \S+: table \S+ formed, (\d+) people")).Success) return m.Groups[1].Value == "1" ? "Nobody else came: drafting with bots." : "Draft table found: " + m.Groups[1].Value + " players. Press Ready in the game.";
            if ((m = Regex.Match(l, @"FD premier \S+: table cancelled \((.+)\)")).Success) return "Draft table cancelled: " + m.Groups[1].Value + ".";
            if (l.Contains("matchmaking server unreachable")) return "Can't reach the matchmaking server: check your internet connection.";
            if (l.Contains("[mtga] game over")) return "Game over. Close the game window to finish.";
            if (l.Contains("game thread died")) return "The game stopped unexpectedly (see the details below).";
            return null;
        }
    }
}
