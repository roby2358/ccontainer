# Appended to /etc/zsh/zshenv. The home volume outlives the image, so hook the
# image's zshrc into ~/.zshrc at run time instead of baking a ~/.zshrc.
if [[ -o interactive ]] && ! grep -qF /etc/ccontainer/zshrc "$HOME/.zshrc" 2>/dev/null; then
    printf '\nsource /etc/ccontainer/zshrc\n' >> "$HOME/.zshrc"
fi
