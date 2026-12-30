using System;
using System.Drawing;

namespace Wwm {
    public enum Page { Unknown, Settings, Dialog }

    public sealed class View {
        public Page Page;
        public Point Target, Confirm;
        public int Ink;
        internal ushort[] Strokes;

        public bool Matches(View other) {
            return other != null && Page == other.Page &&
                Math.Abs(Target.X - other.Target.X) <= 5 &&
                Math.Abs(Target.Y - other.Target.Y) <= 5;
        }

        // Compare bright text strokes, tolerating a blinking caret. Never treat missing samples as a match.
        public bool SameEntry(View other) {
            if (!Matches(other) || Page != Page.Dialog || Ink <= 12 || other.Ink <= 12 ||
                Math.Abs(Ink - other.Ink) > 6 || Strokes == null || other.Strokes == null ||
                Strokes.Length == 0 || Strokes.Length != other.Strokes.Length) return false;
            int changed = 0;
            for (int i = 0; i < Strokes.Length; i++)
                if (Strokes[i] != other.Strokes[i] && ++changed > 3) return false;
            return true;
        }
    }

    public static class Recognition {
        // Reference coordinates are from the 2048 x 1152 client area.
        sealed class Samples {
            readonly Bitmap image;
            readonly double scale, x0, y0;

            public Samples(Bitmap bmp, double scale, double x0, double y0) {
                image = bmp;
                this.scale = scale;
                this.x0 = x0;
                this.y0 = y0;
            }

            public Point At(int x, int y) {
                return new Point((int)Math.Round(x0 + x * scale), (int)Math.Round(y0 + y * scale));
            }

            int Light(int x, int y) {
                Point p = At(x, y);
                if (p.X < 0 || p.Y < 0 || p.X >= image.Width || p.Y >= image.Height) return -1;
                Color c = image.GetPixel(p.X, p.Y);
                return (c.R * 3 + c.G * 6 + c.B) / 10;
            }

            bool Arrow(int y) {
                int face = (Light(1091,y-14) + Light(1119,y-14) +
                            Light(1091,y+14) + Light(1119,y+14)) / 4;
                if (face < 172 || face < Light(1050,y) + 12) return false;
                int edge = 255;
                for (int x = 1080; x <= 1084; x++)
                    edge = Math.Min(edge, Light(x, y));
                if (edge > face - 32) return false;
                int mark = 0;
                for (int x = 1096; x <= 1115; x++)
                    if (Light(x,y) < face - 36 || Light(x,y-3) < face - 36) mark++;
                return mark >= 2;
            }

            public bool Menu() {
                return Light(1030,348) >= 122 && Light(1030,348) < 241 &&
                       Arrow(348) && Arrow(276) && Arrow(419);
            }

            public bool Modal() {
                int bar = Light(1250,585);
                if (bar < 28 || bar > 166 || bar < Light(1250,546) + 10 ||
                    bar < Light(1250,624) + 10 || Light(1010,545) > 115) return false;

                // Round sound icon beside the field, plus both dark-to-light keycaps.
                int icon = (Light(637,585) + Light(667,585) + Light(652,568) + Light(652,602)) / 4;
                if (icon < 95 || icon < Light(617,585) + 45) return false;
                int esc = Math.Max(Light(892,745), Light(932,765));
                int space = Math.Max(Light(1031,744), Light(1098,765));
                return esc >= 100 && space >= 100 && Light(1080,721) < 103 &&
                       Math.Min(esc,space) > Light(1006,755) + 48;
            }

            // Count columns containing bright strokes, ignoring the faint placeholder and caret.
            public View Dialog() {
                View view = new View { Page = Page.Dialog, Target = At(1034,585),
                    Confirm = At(1136,755), Strokes = new ushort[326] };
                for (int x = 704; x <= 1354; x += 2) {
                    int bits = 0;
                    int bg = (Light(x,565) + Light(x,605)) / 2;
                    for (int y = 572; y <= 598; y += 2) {
                        if (Light(x,y) > bg + 52) bits |= 1 << ((y-572)/2);
                    }
                    if ((bits & (bits - 1)) != 0) {
                        view.Strokes[(x-704)/2] = (ushort)bits;
                        view.Ink += 2;
                    }
                }
                return view;
            }
        }

        public static View Inspect(Bitmap bmp) {
            if (bmp.Width < 800 || bmp.Height < 450) return new View();
            double height = bmp.Height / 1152.0;
            double fit = Math.Min(bmp.Width / 2048.0, height);
            double[] scales = { fit, height, fit * .99, fit * 1.01, fit * .95, fit * 1.05, fit * .9, fit * 1.1, fit * .85, fit * .8, fit * .75, fit * 1.2, fit * 1.25 };
            foreach (double s in scales) {
                double left = bmp.Width / 2.0 - 1024 * s, top = bmp.Height / 2.0 - 576 * s;
                Samples m = new Samples(bmp,s,left,top);
                if (m.Modal()) return m.Dialog();
                // Game layouts may anchor the settings rows to the top left or the center.
                foreach (Samples a in new Samples[] { m, new Samples(bmp,s,0,0), new Samples(bmp,s,left,0), new Samples(bmp,s,0,top) }) {
                    if (a.Menu()) return new View { Page = Page.Settings, Target = a.At(1105,348) };
                }
            }
            return new View();
        }
    }
}
