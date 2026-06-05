#!/bin/bash

# 
DIRECTORY="/tmp/faxsend"

# (pdf, tif, tiff)
for file in "$DIRECTORY"/*.{pdf,tif,tiff}; do
    [ -e "$file" ] || continue

    # 
    filename=$(basename -- "$file")
    phone_number="${filename%%.*}"

    # sendfax 
    echo "Sending fax to $phone_number using file $file..."
    sendfax -n -d "$phone_number" "$file"

    # 
    if [ $? -eq 0 ]; then
        echo "Fax sent successfully to $phone_number. Deleting file $file..."
        rm "$file"  # 
    else
        echo "Failed to send fax to $phone_number. File $file not deleted."
    fi
done
