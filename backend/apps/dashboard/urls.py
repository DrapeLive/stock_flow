from django.urls import path
from .views import AdminDashboardView, AdminAnalyticsView, AgentAnalyticsView

urlpatterns = [
    path('', AdminDashboardView.as_view()),
    path('analytics/', AdminAnalyticsView.as_view(), name='admin-analytics'),
    path('agent-analytics/', AgentAnalyticsView.as_view(), name='agent-analytics'),
]
