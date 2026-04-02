"""
GROOVY BOX — start
"""
import sys
import traceback

def main():
    import customtkinter as ctk
    ctk.set_appearance_mode("dark")
    ctk.set_default_color_theme("dark-blue")
    from app_shell import GroovyBoxApp
    root = ctk.CTk()
    app = GroovyBoxApp(root)
    root.mainloop()

if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print("\n" + "="*60)
        print("FOUT bij opstarten:")
        print("="*60)
        traceback.print_exc()
        print("="*60)
        print("\nDruk op ENTER om te sluiten...")
        input()
        sys.exit(1)
