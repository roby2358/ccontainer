# List available commands
list:
    @just --list

# Force a fresh image (pull the base, build with no cache)
re:
    ./rebuild.sh

# Build the image if needed and start the container
up:
    ./run.sh
