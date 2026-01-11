#!/bin/bash
# Title: hs2dwpa
# Description: Upload handshakes to wpa-sec.stanev.org
# Author: Linus <dunkelmann@dunkelheim>
# Version: 0.1

# Global configuration
API_URL="https://wpa-sec.stanev.org/"
API_KEY="yourSecretKey"  # IMPORTANT: CHANGE THIS!

HANDSHAKE_PATH="/root/loot/handshakes"
UPLOAD_DIR="${HANDSHAKE_PATH}/uploaded"
BACKUP_DIR="${HANDSHAKE_PATH}/backup_2200"

# Check if required tools are installed
check_requirements() {
    local missing_tools=()
    
    # Check for curl
    if ! command -v curl &> /dev/null; then
        missing_tools+=("curl")
    fi
    
    if [ ${#missing_tools[@]} -gt 0 ]; then
        LOG "ERROR: The following required tools are not installed:"
        for tool in "${missing_tools[@]}"; do
            LOG "  - $tool"
        done
        LOG "Please install them before running this script."
        exit 1
    fi
    
    LOG "All required tools are available."
}

# Check if wpa-sec is reachable
check_wpasec_connection() {
    LOG "Checking connection to wpa-sec.stanev.org..."
    
    # Try to connect to wpa-sec with timeout
    if curl -s --max-time 10 "${API_URL}" > /dev/null 2>&1; then
        LOG "✓ wpa-sec.stanev.org is reachable"
        return 0
    else
        LOG "ERROR: Cannot connect to wpa-sec.stanev.org"
        LOG "Possible reasons:"
        LOG "  - No internet connection"
        LOG "  - wpa-sec.stanev.org is down"
        LOG "  - Network firewall blocking the connection"
        LOG "  - DNS resolution issues"
        LOG " "
        LOG "Please check your network connection and try again."
        return 1
    fi
}

# Upload function
wpa_upload() {
    if [ ! -f "$1" ]; then
        LOG "Error: File '$1' not found"
        return 1
    fi
    
    if [[ ! "$1" =~ \.(pcap|pcapng)$ ]]; then
        LOG "Error: Only .pcap or .pcapng files are supported"
        return 1
    fi
    
    local response
    response=$(curl -s -w "\n%{http_code}" \
        -A "wpa-upload/1.0" \
        -b "key=$API_KEY" \
        -F "file=@$1" \
        "${API_URL}?submit" 2>/dev/null)
    
    local http_code="${response##*$'\n'}"
    local content="${response%$'\n'*}"
    
    case "$content" in
        "Not a valid capture file. We support pcap and pcapng.")
            LOG "Error: Invalid capture file"
            return 1
            ;;
        "No valid handshakes/PMKIDs found in submitted file.")
            LOG "Error: No valid handshakes found"
            return 1
            ;;
        *)
            LOG "Success: $content"
            return 0
            ;;
    esac
}

# Count pcap files function
count_pcap_files() {
    local count=0
    for file in "$HANDSHAKE_PATH"/*; do
        [ -e "$file" ] || continue
        [ -f "$file" ] || continue
        filename=$(basename "$file")
        if [[ "$filename" =~ \.(pcap|pcapng)$ ]]; then
            ((count++))
        fi
    done
    echo "$count"
}

# Count all files in directory
count_all_files() {
    local count=0
    for file in "$HANDSHAKE_PATH"/*; do
        [ -e "$file" ] || continue
        [ -f "$file" ] || continue
        ((count++))
    done
    echo "$count"
}

# Main execution starts here

# Check if all required tools are installed
LOG "Checking system requirements..."
check_requirements

# Check if wpa-sec is reachable
if ! check_wpasec_connection; then
    LOG " "
    LOG "Aborting script execution."
    exit 1
fi

# Check if handshake directory exists
if [ ! -d "$HANDSHAKE_PATH" ]; then
    LOG "ERROR: Directory $HANDSHAKE_PATH does not exist!"
    LOG "This script requires the handshake directory."
    exit 1
fi

LOG "Handshake directory found: $HANDSHAKE_PATH"

# Check and create uploaded directory
if [ ! -d "$UPLOAD_DIR" ]; then
    LOG "Creating uploaded directory..."
    mkdir -p "$UPLOAD_DIR"
    LOG "Upload directory created: $UPLOAD_DIR"
else
    LOG "Upload directory already exists: $UPLOAD_DIR"
fi

# Check and create backup_2200 directory
if [ ! -d "$BACKUP_DIR" ]; then
    LOG "Creating backup_2200 directory..."
    mkdir -p "$BACKUP_DIR"
    LOG "Backup directory created: $BACKUP_DIR"
else
    LOG "Backup directory already exists: $BACKUP_DIR"
fi

# Count files before processing
LOG " "
LOG "Scanning directory for files..."
pcap_count=$(count_pcap_files)
file_count_2200=0
file_count_other=0
total_files=$(count_all_files)

for file in "$HANDSHAKE_PATH"/*; do
    [ -e "$file" ] || continue
    [ -f "$file" ] || continue
    filename=$(basename "$file")
    
    if [[ "$filename" =~ \.2200$ ]]; then
        ((file_count_2200++))
    elif [[ ! "$filename" =~ \.(pcap|pcapng)$ ]]; then
        ((file_count_other++))
    fi
done

LOG "Found:"
LOG "- $pcap_count pcap file(s) for upload"
LOG "- $file_count_2200 .2200 file(s) for backup"
LOG "- $file_count_other other file(s) to skip"

# Check if there are any files to process
if [ $total_files -eq 0 ]; then
    LOG " "
    LOG "NO FILES FOUND"
    LOG "No files found in handshake directory: $HANDSHAKE_PATH"
    LOG "Please add pcap or .2200 files to this directory."
    ERROR_DIALOG "NO FILES FOUND"
    exit 0
fi

# Check if there are any pcap or .2200 files
if [ $pcap_count -eq 0 ] && [ $file_count_2200 -eq 0 ]; then
    LOG " "
    LOG "NOTHING TO DO"
    LOG "No pcap or .2200 files found."
    LOG "Found $file_count_other unsupported file(s)"
    LOG "Supported formats: .pcap, .pcapng (for upload), .2200 (for backup)"
    ERROR_DIALOG "NO FILES FOUND"
    exit 0
fi

# Ask for confirmation before proceeding
if [ $pcap_count -gt 0 ] || [ $file_count_2200 -gt 0 ]; then
    LOG " "
    LOG "Ready to process files:"
    if [ $pcap_count -gt 0 ]; then
        LOG "- Upload $pcap_count pcap file(s) to wpa-sec.stanev.org"
    fi
    if [ $file_count_2200 -gt 0 ]; then
        LOG "- Move $file_count_2200 .2200 file(s) to backup directory"
    fi
    
    CONFIRMATION_DIALOG "Continue with file processing?" || exit 0
else
    LOG " "
    LOG "No files to process in $HANDSHAKE_PATH"
    exit 0
fi

LOG " "
LOG "Starting file processing..."

# Counter for processed files
count_2200=0
count_pcap_processed=0
count_other=0
count_upload_success=0
count_upload_failed=0

# Process all files in handshake directory
for file in "$HANDSHAKE_PATH"/*; do
    # Skip if no files found
    [ -e "$file" ] || continue
    
    # Skip if it's a directory
    [ -f "$file" ] || continue
    
    filename=$(basename "$file")
    
    case "$filename" in
        *.2200)
            mv "$file" "$BACKUP_DIR/"
            ((count_2200++))
            LOG "Moved $filename to backup directory"
            ;;
        *.pcap|*.pcapng)
            # Upload the file
            if wpa_upload "$file"; then
                ((count_upload_success++))
                # Move to uploaded directory after successful upload
                mv "$file" "$UPLOAD_DIR/"
                LOG "Upload successful, moved $filename to uploaded directory"
            else
                ((count_upload_failed++))
                LOG "Upload failed for $filename"
            fi
            ((count_pcap_processed++))
            ;;
        *)
            LOG "Skipping $filename (unsupported format)"
            ((count_other++))
            ;;
    esac
done

# Show final statistics
LOG " "
LOG "File processing completed:"
if [ $count_2200 -gt 0 ]; then
    LOG "- $count_2200 .2200 file(s) moved to backup"
fi
if [ $count_pcap_processed -gt 0 ]; then
    LOG "- $count_pcap_processed pcap file(s) processed:"
    LOG "  • $count_upload_success successful upload(s)"
    LOG "  • $count_upload_failed failed upload(s)"
fi
if [ $count_other -gt 0 ]; then
    LOG "- $count_other other file(s) skipped"
fi
if [ $count_pcap_processed -eq 0 ] && [ $count_2200 -eq 0 ]; then
    LOG "- No files were processed"
fi

LOG " "
LOG "Script execution completed."
