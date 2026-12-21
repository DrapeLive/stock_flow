from rest_framework import serializers
from .models import Brand


class BrandSerializer(serializers.ModelSerializer):
    logo_url = serializers.SerializerMethodField()

    class Meta:
        model = Brand
        fields = ['id', 'name', 'phone', 'email', 'address_line1', 'address_line2', 'logo', 'logo_url', 'gst', 'created_at', 'updated_at']
        read_only_fields = ['created_at', 'updated_at']

    def get_logo_url(self, obj):
        request = self.context.get('request')
        if obj.logo and request:
            return request.build_absolute_uri(obj.logo.url)
        return None


class CompanyLogoSerializer(BrandSerializer):
    logo = serializers.ImageField(write_only=True)

    class Meta(BrandSerializer.Meta):
        fields = ['id', 'name', 'logo_url', 'logo']
        read_only_fields = ['id', 'name', 'logo_url']

    def validate_logo(self, logo):
        if logo.size > 1024 * 1024 or logo.image.format not in {'JPEG', 'PNG'}:
            raise serializers.ValidationError('Choose a JPEG or PNG logo under 1 MB.')
        return logo

    def update(self, instance, validated_data):
        instance.logo = validated_data['logo']
        instance.save(update_fields=['logo', 'updated_at'])
        return instance
