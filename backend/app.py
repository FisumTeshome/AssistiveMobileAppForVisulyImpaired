import sys
import os
from flask import Flask, request, jsonify
import cv2
import torch
import numpy as np
from PIL import Image
from flask_cors import CORS
import logging

# Setup logging
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

# Ensure YOLOv5 can be imported
sys.path.append(os.path.join(os.getcwd(), "yolov5"))
from yolov5.models.common import DetectMultiBackend
from yolov5.utils.general import non_max_suppression

# Initialize Flask app
app = Flask(__name__)
CORS(app)  # Enable CORS for all routes

# Load YOLOv5 model
model_path = "yolov5/yolov5s.pt"  # Ensure this file exists
try:
    model = DetectMultiBackend(model_path, device="cpu")
    model.eval()
    logger.info("YOLOv5 model loaded successfully")
except Exception as e:
    logger.error(f"Failed to load YOLOv5 model: {str(e)}")
    raise

def preprocess_image(image):
    """
    Preprocess image for YOLOv5: resize, normalize, and add batch dimension.
    """
    try:
        # Convert PIL Image to NumPy array (RGB)
        image = np.array(image)
        # logger.info(f"Preprocess: Image shape before resize: {image.shape}")
        if image.shape[-1] != 3:  # Ensure RGB
            logger.error(f"Invalid image channels: {image.shape[-1]}")
            raise ValueError("Image must be RGB")
        
        # Resize to 640x640
        image = cv2.resize(image, (640, 640))
        
        # Convert to tensor, normalize, and transpose to [C, H, W]
        image = torch.from_numpy(image).float() / 255.0  # Normalize to [0, 1]
        image = image.permute(2, 0, 1)  # [H, W, C] -> [C, H, W]
        
        # Add batch dimension: [C, H, W] -> [1, C, H, W]
        image = image.unsqueeze(0)
        
        # logger.info(f"Preprocess: Final tensor shape: {image.shape}")
        return image
    except Exception as e:
        logger.error(f"Error preprocessing image: {str(e)}")
        raise

def detect_objects(image):
    """
    Run YOLOv5 inference on the image.
    """
    try:
        # Preprocess image
        image_tensor = preprocess_image(image)
        
        # Run inference
        with torch.no_grad():
            results = model(image_tensor)
        
        # logger.info(f"Model output type: {type(results)}, content: {results}")
        
        # Apply non-maximum suppression to raw outputs
        conf_thres = 0.1  # Confidence threshold
        iou_thres = 0.45   # IoU threshold
        results = non_max_suppression(results, conf_thres=conf_thres, iou_thres=iou_thres)[0]
        
        # Process detections
        detections = []
        if results is not None and len(results) > 0:
            # Scale coordinates back to image size (640x640)
            scale = 640.0 / max(image.size)  # Assuming original image size
            for *xyxy, conf, cls in results:
                detections.append({
                    "name": model.names[int(cls)],
                    "confidence": float(conf),
                    "bbox": [
                        float(xyxy[0]) * scale,
                        float(xyxy[1]) * scale,
                        float(xyxy[2]) * scale,
                        float(xyxy[3]) * scale
                    ]
                })
        
        # logger.info(f"Detected {len(detections)} objects")
        return detections
    except Exception as e:
        logger.error(f"Error in detect_objects: {str(e)}")
        raise

@app.route('/health', methods=['GET'])
def health_check():
    return jsonify({"status": "Backend is healthy"}), 200

@app.route('/', methods=['GET'])
def home():
    return jsonify({"message": "Welcome to the backend!"}), 200

@app.route("/detect", methods=["POST"])
def detect():
    try:
        if "image" not in request.files:
            logger.error("No image uploaded")
            return jsonify({"error": "No image uploaded"}), 400

        image_file = request.files["image"]
        image = Image.open(image_file)
        
        # Log image details
        # logger.info(f"Received image: size={image.size}, mode={image.mode}")
        
        # Verify image mode
        if image.mode != "RGB":
            # logger.warning(f"Converting image from {image.mode} to RGB")
            image = image.convert("RGB")
        
        # Detect objects
        detections = detect_objects(image)
        
        # Log detections
        # logger.info(f"Returning detections: {detections}")
        
        return jsonify({"objects": detections})
    except Exception as e:
        logger.error(f"Error processing /detect request: {str(e)}")
        return jsonify({"error": str(e)}), 500

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
